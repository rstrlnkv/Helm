"""Exercise the release handoff using synthetic plist data and a signature stub only."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess as sp
import sys
import tempfile
import zipfile

scripts = Path(__file__).resolve().parent
os.environ.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1',
                  GIT_AUTHOR_NAME='Fixture', GIT_AUTHOR_EMAIL='fixture@example.invalid',
                  GIT_COMMITTER_NAME='Fixture', GIT_COMMITTER_EMAIL='fixture@example.invalid',
                  HELM_CHANNEL='BETA')
os.environ.pop('HELM_RELEASE_REGISTER', None)


def git(*args):
    return sp.check_output(['git', *args], text=True).strip()


def run(argv, reject=None):
    result = sp.run(argv, capture_output=True, text=True)
    if reject is None:
        assert result.returncode == 0, result.stderr
    else:
        assert result.returncode != 0 and reject in result.stderr, result.stderr
    return result.stdout.strip()


with tempfile.TemporaryDirectory() as work:
    tmp = Path(work).resolve()
    os.environ['TMPDIR'] = str(tmp)
    repo = tmp / 'source'
    repo.mkdir()
    os.chdir(repo)
    git('init', '-q')
    source = Path('Resources/HelmApp/Info.plist')
    source.parent.mkdir(parents=True)
    source.write_bytes(plistlib.dumps(dict(CFBundleShortVersionString='1.2.3')))
    Path('Scripts').mkdir()
    for name in ['release-stage.py', 'staged-bundle.sh', 'make-zip.sh', 'make-dmg.sh']:
        shutil.copyfile(scripts / name, Path('Scripts') / name)
    git('add', '.')
    git('commit', '-qm', 'Fixture')
    sha = git('rev-parse', 'HEAD')
    outputs = set()
    for number in ('41', '42'):
        request = 'bid1-1-test-' + number
        os.environ['HELM_RELEASE_REQUEST'] = request
        stage = tmp / ('helm-package-' + request)
        stage.mkdir(mode=0o700)
        app = stage / 'Helm.app'
        main = app / 'Contents'
        helper = main / 'Helpers/Helm Launchpad.app/Contents'
        for root, exe in ((main, 'HelmApp'), (helper, 'HelmLaunchpadHelper')):
            (root / 'MacOS').mkdir(parents=True)
            (root / 'MacOS' / exe).write_bytes(b'fixture')
            metadata = dict(CFBundleVersion=number, CFBundleShortVersionString='1.2.3', CFBundleExecutable=exe)
            if root == main:
                metadata.update(CFBundleIdentifier='com.helm.app', HelmChannel='BETA')
            else:
                metadata.update(CFBundleIdentifier='com.helm.app.launchpad', HelmParentBundleID='com.helm.app')
            (root / 'Info.plist').write_bytes(plistlib.dumps(metadata))
        verify = [sys.executable, scripts / 'release-stage.py', stage, request]
        seal = verify + ['--seal', sha, number, '1.2.3', 'BETA']
        run(verify, 'Missing or linked release receipt')
        run(seal[:-3] + ['50', '1.2.3', 'BETA'], 'Wrong app or helper')
        run(seal[:-4] + ['a' * 40, number, '1.2.3', 'BETA'], 'Source changed')
        run(seal)
        run(verify)
        run(verify[:-1] + ['bid1-1-different'], 'Wrong release request')
        check = ['/bin/bash', '-euc', '''
            REPO_ROOT="$PWD"
            SCRIPT_DIR="$1"
            codesign() { echo Signature=adhoc >&2; }
            source "$SCRIPT_DIR/staged-bundle.sh"
            printf '%s' "$OUTPUT_DIR/Helm-$VERSION.zip"
        ''', 'fixture', scripts]
        if sys.platform == 'darwin':
            archive = run(check)
            assert archive == str(stage / 'Helm-1.2.3.zip')
            outputs.add(archive)
            run(['/bin/bash', '-euc', '''codesign() { echo Signature=adhoc >&2; }
source Scripts/make-zip.sh'''])
            with zipfile.ZipFile(archive) as z:
                assert plistlib.loads(z.read('Helm.app/Contents/Info.plist'))['CFBundleVersion'] == number
            # Stop before loading dependencies or running the actual image builder.
            run(['/bin/bash', '-euc', '''codesign() { echo Signature=adhoc >&2; }
swift() { echo 'drawing stub' >&2; return 17; }
source Scripts/make-dmg.sh'''], 'drawing stub')
            assert not list(tmp.glob('helm-dmg-stage.*'))
        for path, error in ((stage, 'private release stage'), (app, 'linked app'),
                            (stage / 'release.json', 'linked release receipt'),
                            (helper / 'Info.plist', 'Linked path')):
            saved = path.rename(tmp / 'saved')
            path.symlink_to(saved)
            run(check, error)
            path.unlink()
            saved.rename(path)
        os.environ['HELM_CHANNEL'] = 'DEV'
        run(check, 'Wrong release number or channel')
        os.environ['HELM_CHANNEL'] = 'BETA'
        for path, error in ((helper / 'Info.plist', 'Wrong app or helper'),
                            (main / 'Info.plist', 'Wrong app or helper'),
                            (main / 'MacOS/HelmApp', 'differs from the reserved stage')):
            original = path.read_bytes()
            if path.name == 'Info.plist':
                path.write_bytes(plistlib.dumps(dict(plistlib.loads(original), CFBundleVersion='99')))
            else:
                path.write_bytes(b'other')
            run(check, error)
            path.write_bytes(original)
        run(verify)
    if sys.platform == 'darwin':
        assert len(outputs) == 2
    source.write_bytes(b'dirty')
    run(check, 'Source changed')
    git('commit', '-qam', 'Source moved')
    run(check, 'Source changed')
    print('PASS stage identity, path isolation, changed source, app/helper numbers, links and replaced bytes')
