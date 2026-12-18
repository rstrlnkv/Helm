"""Run the real packaging entry points in a disposable, offline fixture."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
from unittest.mock import patch

root = Path(__file__).resolve().parents[1]
measure = runpy.run_path(str(root / 'Scripts/rc-install-receipt.py'))['measure']


def exercise(tmp):
    source = tmp / 'source'
    source.mkdir()
    scripts = source / 'Scripts'
    scripts.mkdir()
    for name in ('package-app.sh', 'release-stage.py', 'staged-bundle.sh', 'make-zip.sh'):
        shutil.copyfile(root / 'Scripts' / name, scripts / name)
    for name in ('HelmApp', 'HelmLaunchpadHelper'):
        shutil.copytree(root / 'Resources' / name, source / 'Resources' / name)
    icon = source / 'Resources/Icon/Helm.icon/Assets/helm-ring.svg'
    icon.parent.mkdir(parents=True)
    icon.write_text('fixture')
    (source / 'NOTICE.md').write_text('fixture')
    build = source / '.build/release'
    (build / 'Fake.bundle').mkdir(parents=True)
    for name in ('HelmApp', 'HelmLaunchpadHelper'):
        (build / name).write_bytes(name.encode())
    (scripts / 'signing-identity.sh').write_text('echo -\n')
    (scripts / 'release-number.py').write_text('''import sys
assert sys.argv[1] == "fixture-only" and sys.argv[4] == "STABLE"
print(1234)
''')
    request = 'bid1-1-internal-rc'
    env = dict(PATH='/usr/bin:/bin', TMPDIR=str(tmp), HOME=str(tmp), HELM_CHANNEL='RC',
               GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1', GIT_AUTHOR_NAME='Fixture',
               GIT_AUTHOR_EMAIL='test@example.invalid', GIT_COMMITTER_NAME='Fixture',
               GIT_COMMITTER_EMAIL='test@example.invalid')
    for args in (['init', '-q'], ['add', '-f', '.'], ['commit', '-qm', 'Fixture']):
        subprocess.run(['git'] + args, cwd=source, env=env, check=True)

    def invoke(script, refusal=None):
        # No tool in this fixture can reserve, sign, install or publish.
        setup = """
swift() { :; }
xattr() { :; }
codesign() { echo Signature=adhoc >&2; }
xcrun() {
  while [ $# -gt 0 ]; do
    case "$1" in --compile) out="$2";; --app-icon) icon="$2";; esac
    shift
  done
  touch "$out/Assets.car" "$out/$icon.icns"
}
source "Scripts/$1"
"""
        run = subprocess.run(['/bin/bash', '-c', setup, 'fixture', script], env=env,
                             cwd=source, text=True, capture_output=True)
        if refusal:
            assert run.returncode and refusal in run.stderr, run.stderr
        else:
            assert not run.returncode, run.stderr

    invoke('package-app.sh', 'requires a release request')
    env.update(HELM_RELEASE_REQUEST=request, HELM_RELEASE_REGISTER='fixture-only', HELM_SIGN_IDENTITY='-')
    invoke('package-app.sh')
    stage = tmp / ('helm-package-' + request)
    facts = json.loads((stage / 'release.json').read_text())
    assert facts['channel'] == 'RC' and facts['reservationChannel'] == 'STABLE' and facts['number'] == '1234'
    invoke('make-zip.sh')
    archive = stage / ('Helm-' + facts['version'] + '.zip')
    initial = hashlib.sha256(archive.read_bytes()).hexdigest()
    invoke('make-zip.sh', 'RC archive already attempted')
    env['HELM_CHANNEL'] = 'STABLE'
    invoke('make-zip.sh', 'Wrong release number or channel')
    installed = tmp / 'Helm.app'
    subprocess.run(['/usr/bin/ditto', '-x', '-k', str(archive), str(tmp)], check=True)
    with patch.dict(measure.__globals__, identity=lambda *args: 'c' * 40, volume_id=lambda app: 'fixture'):
        result = measure(archive, installed)
        assert result['sha256'] == initial and result['number'] == 1234
        altered = tmp / 'negative' / 'Helm.app'
        shutil.copytree(installed, altered)
        binary = altered / 'Contents/MacOS/HelmApp'
        binary.write_bytes(b'X' * binary.stat().st_size)
        try:
            measure(archive, altered)
        except ValueError as error:
            assert 'Installed bytes differ' in str(error)
        else:
            raise AssertionError('Changed installation was accepted')
        assert result == measure(archive, installed)
    print('PASS RC packaging, immutable ZIP and installation binding', initial)
    return result, archive, installed


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as work:
        exercise(Path(work).resolve())
