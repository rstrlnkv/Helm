"""Emit unsigned JSON for review and external Ed25519 signing. Never reads a signing key."""
import argparse
import hashlib
import json
import plistlib
import re
import sys
import time
import zipfile
from pathlib import Path


def manifest(path, tag, commit, revision, issued, withdrawn):
    if not 0 < revision < 2**63 or issued <= 0:
        raise ValueError("Invalid distribution revision or issue time")
    if not re.fullmatch(r"[a-f0-9]{40}", commit):
        raise ValueError("Expected the full source commit SHA")
    with zipfile.ZipFile(path) as archive:
        def plist(name):
            if archive.namelist().count(name) != 1:
                raise ValueError("Missing or duplicate " + name)
            return plistlib.loads(archive.read(name))
        app = plist("Helm.app/Contents/Info.plist")
        helper = plist("Helm.app/Contents/Helpers/Helm Launchpad.app/Contents/Info.plist")
    version = app["CFBundleShortVersionString"]
    number = app["CFBundleVersion"]
    phase = app["HelmChannel"]
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version):
        raise ValueError("Invalid version")
    if not re.fullmatch(r"[1-9][0-9]*", number):
        raise ValueError("Invalid build")
    labels = {"BETA": ["-beta.", ".BETA."], "DEV": ["-alpha.", ".DEV."]}
    suffixes = [""] if phase == "STABLE" else [s + number for s in labels[phase]]
    if tag not in ["v" + version + s for s in suffixes] or path.name != f"Helm-{version}.zip":
        raise ValueError("Tag or ZIP name does not match the payload")
    if (app["CFBundleIdentifier"] != "com.helm.app"
            or helper["CFBundleIdentifier"] != "com.helm.app.launchpad"
            or helper["HelmParentBundleID"] != app["CFBundleIdentifier"]
            or helper["CFBundleShortVersionString"] != version or helper["CFBundleVersion"] != number):
        raise ValueError("App and helper identity mismatch")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    audience = ["stable", "beta", "dev"]
    decision = dict(revision=revision, issued=issued, expires=issued + 90 * 86400,
                    audience=audience[audience.index(phase.lower()):], withdrawn=withdrawn)
    return dict(schema=2, distribution=decision, repository="rstrlnkv/Helm", commit=commit, tag=tag, platform="macOS",
                bundleID=app["CFBundleIdentifier"], helperID=helper["CFBundleIdentifier"],
                signatureKind="adhoc", version=version, phase=phase.lower(), build=int(number),
                asset=path.name, sha256=digest.hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("tag")
    parser.add_argument("commit")
    parser.add_argument("--revision", type=int, required=True)
    parser.add_argument("--withdrawn", action="store_true")
    args = parser.parse_args()
    try:
        payload = manifest(args.zip, args.tag, args.commit, args.revision, int(time.time()), args.withdrawn)
    except (ValueError, KeyError, OSError, zipfile.BadZipFile) as error:
        parser.error(str(error))
    sys.stdout.write(json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n")
