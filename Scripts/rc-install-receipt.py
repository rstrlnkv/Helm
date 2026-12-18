"""Measure one installed RC against its original ZIP. Emit installer evidence on stdout only."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import zipfile


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def digest(stream):
    sha = hashlib.sha256()
    for block in iter(lambda: stream.read(1024 * 1024), b''):
        sha.update(block)
    return sha.hexdigest()


def inventory(app):
    files = {}
    for item in app.rglob('*'):
        info = item.lstat()
        if stat.S_ISDIR(info.st_mode):
            continue
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1, 'Unexpected bundle entry')
        files[item.relative_to(app.parent).as_posix()] = info
    return files


def match_archive(archive, app):
    files = inventory(app)
    with archive.open('rb') as raw:
        sha = digest(raw)
        with zipfile.ZipFile(raw) as z:
            seen = set()
            for item in z.infolist():
                name = item.filename
                require(name == item.orig_filename and name not in seen and not name.startswith('/')
                        and '..' not in name.split('/'), 'Invalid or duplicate ZIP path')
                seen.add(name)
                mode = item.external_attr >> 16
                require(not stat.S_ISLNK(mode), 'Linked ZIP entry')
                if name.startswith('__MACOSX/') or item.is_dir():
                    continue
                # ditto restores AppleDouble records as extended attributes.
                path = Path(name)
                if path.name.startswith('._') and name not in files:
                    peer = path.with_name(path.name[2:]).as_posix()
                    with z.open(item) as metadata:
                        require((peer in z.NameToInfo or peer + '/' in z.NameToInfo)
                                and metadata.read(4) == bytes.fromhex('00051607'), 'Invalid AppleDouble record')
                    continue
                info = files.pop(name, None)
                require(info and stat.S_ISREG(mode) and info.st_size == item.file_size
                        and (info.st_mode & 0o111) == (mode & 0o111), 'ZIP inventory differs')
                with z.open(item) as source, (app.parent / name).open('rb') as installed:
                    require(digest(source) == digest(installed), 'Installed bytes differ from ZIP')
        raw.seek(0)
        require(not files and digest(raw) == sha, 'Incomplete or changing archive')
    return sha


def identity(bundle, identifier):
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(bundle)], check=True)
    details = subprocess.check_output(['/usr/bin/codesign', '-dv', '--verbose=4', str(bundle)],
                                      stderr=subprocess.STDOUT, text=True).splitlines()
    hashes = [line[7:] for line in details if line.startswith('CDHash=')]
    require('Signature=adhoc' in details and 'Identifier=' + identifier in details
            and len(hashes) == 1 and re.fullmatch('[a-f0-9]{40}', hashes[0]), 'Invalid code identity')
    return hashes[0]


def volume_id(app):
    # Resolve the actual device even on a firmlinked APFS Data volume.
    device = subprocess.check_output(['/usr/bin/stat', '-f', '%Sd', str(app)], text=True).strip()
    require(re.fullmatch(r'disk[0-9]+(?:s[0-9]+)*', device), 'Unknown volume device')
    info = plistlib.loads(subprocess.check_output(['/usr/sbin/diskutil', 'info', '-plist', device]))
    return info['VolumeUUID']


def measure(archive, app):
    require(app.name == 'Helm.app' and app.is_dir() and app.resolve() == app
            and archive.is_file() and archive.resolve() == archive, 'Use absolute physical paths')
    before = app.stat()
    helper = app / 'Contents/Helpers/Helm Launchpad.app'
    inventory(app)
    main, nested = [plistlib.loads((b / 'Contents/Info.plist').read_bytes()) for b in (app, helper)]
    number, version = main['CFBundleVersion'], main['CFBundleShortVersionString']
    require(main['HelmChannel'] == 'RC' and main['CFBundleIdentifier'] == 'com.helm.app'
            and main['HelmUpdatePublicKey'] == 'a4l3l7NkqiYSUWbIpWe/UmnMLb0FP4TM+ptT99YkrKA='
            and nested['CFBundleIdentifier'] == 'com.helm.app.launchpad'
            and nested['HelmParentBundleID'] == 'com.helm.app'
            and nested['CFBundleVersion'] == number and nested['CFBundleShortVersionString'] == version
            and re.fullmatch('[1-9][0-9]*', number) and archive.name == 'Helm-' + version + '.zip',
            'App, helper or archive identity differs')
    def pair():
        return identity(app, 'com.helm.app'), identity(helper, 'com.helm.app.launchpad')
    codes = pair()
    sha = match_archive(archive, app)
    volume = volume_id(app)
    require(pair() == codes and os.path.samestat(before, app.stat()), 'Installation changed')
    return dict(path=str(app), volume=volume, bundleFileID=before.st_ino, version=version,
                number=int(number), sha256=sha, appHash=codes[0], helperHash=codes[1])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('app', type=Path)
    args = parser.parse_args()
    print(json.dumps(measure(args.archive, args.app), sort_keys=True))
