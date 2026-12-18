"""Bind a private, request-specific package stage to the clean reserved checkout."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess


def require(ok, message):
    if not ok:
        raise ValueError(message)


def git(*args):
    return subprocess.check_output(['git', '--no-replace-objects', *args], text=True).strip()


def inventory(root):
    """Fingerprint the entire signed tree, including paths and modes. Never follow links."""
    result = {}
    for entry in sorted(root.iterdir()):
        require(not entry.is_symlink(), 'Linked path inside release bundle')
        if entry.is_dir():
            result[entry.name] = inventory(entry)
        else:
            require(entry.is_file() and entry.stat().st_nlink == 1, 'Expected a private regular file')
            sha = hashlib.sha256()
            with entry.open('rb') as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b''):
                    sha.update(block)
            result[entry.name] = [entry.stat().st_mode, sha.hexdigest()]
    return result


def check(stage, request, seal):
    require(len(request) <= 100 and re.fullmatch(r'bid1-[1-9][0-9]*-[A-Za-z0-9._-]+', request)
            and stage.name == 'helm-package-' + request, 'Wrong release request or stage')
    app = stage / 'Helm.app'
    receipt = stage / 'release.json'
    require(stage.is_dir() and not stage.is_symlink() and stage.stat().st_uid == os.getuid()
            and stage.stat().st_mode & 0o077 == 0, 'Use a private release stage')
    require(app.is_dir() and not app.is_symlink(), 'Missing or linked app')
    if seal:
        source, number, version, channel = seal
    else:
        require(receipt.is_file() and not receipt.is_symlink() and receipt.stat().st_nlink == 1,
                'Missing or linked release receipt')
        saved = json.loads(receipt.read_bytes())
        source, number, version, channel = (saved[k] for k in ('source', 'number', 'version', 'channel'))
    require(git('rev-parse', '--verify', 'HEAD') == source and not git('status', '--porcelain'),
            'Source changed since reservation')
    require(re.fullmatch(r'[1-9][0-9]*', number) and channel in ('DEV', 'BETA', 'RC', 'STABLE')
            and os.environ.get('HELM_CHANNEL', channel) == channel, 'Wrong release number or channel')
    committed = subprocess.check_output(['git', '--no-replace-objects', 'show',
                                         source + ':Resources/HelmApp/Info.plist'])
    require(plistlib.loads(committed)['CFBundleShortVersionString'] == version,
            'Version differs from the reserved source')
    tree = hashlib.sha256(json.dumps(inventory(app), sort_keys=True).encode()).hexdigest()
    main = app / 'Contents'
    helper = main / 'Helpers/Helm Launchpad.app/Contents'
    for folder, bundle, executable in ((main, 'com.helm.app', 'HelmApp'),
                                      (helper, 'com.helm.app.launchpad', 'HelmLaunchpadHelper')):
        info = plistlib.loads((folder / 'Info.plist').read_bytes())
        require(info['CFBundleIdentifier'] == bundle and info['CFBundleVersion'] == number
                and info['CFBundleShortVersionString'] == version and info['CFBundleExecutable'] == executable
                and (folder / 'MacOS' / executable).is_file(), 'Wrong app or helper build identity')
        if folder == main:
            require(info['HelmChannel'] == channel, 'Wrong app channel')
        else:
            require(info['HelmParentBundleID'] == 'com.helm.app', 'Wrong helper parent')
    facts = dict(source=source, number=number, version=version, channel=channel, request=request, tree=tree)
    if channel == 'RC':
        facts['reservationChannel'] = 'STABLE'
    if seal:
        with receipt.open('x') as stream:
            json.dump(facts, stream, sort_keys=True)
    else:
        require(facts == saved, 'Signed bundle differs from the reserved stage')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('request')
    parser.add_argument('--seal', nargs=4, metavar=('SOURCE', 'NUMBER', 'VERSION', 'CHANNEL'))
    args = parser.parse_args()
    try:
        check(args.stage, args.request, args.seal)
    except (OSError, ValueError, KeyError, TypeError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        parser.error(str(error))
