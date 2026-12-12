"""Convert an Ed25519 public PEM to the Helm pin and optionally check a packaged plist."""
import argparse
import base64
import hashlib
import plistlib
from pathlib import Path


def public_key(path):
    # RFC 8410 SubjectPublicKeyInfo for Ed25519 with absent parameters.
    prefix = bytes.fromhex("302a300506032b6570032100")
    with path.open("rb") as stream:
        if stream.readline(80).strip() != b"-----BEGIN PUBLIC KEY-----":
            raise ValueError("Expected a PUBLIC KEY file")
        lines = stream.read(512).splitlines()
        if not lines or lines[-1] != b"-----END PUBLIC KEY-----" or stream.read(1):
            raise ValueError("Expected one public key")
        der = base64.b64decode(b"".join(lines[:-1]), validate=True)
    if len(der) != len(prefix) + 32 or not der.startswith(prefix):
        raise ValueError("Expected an Ed25519 public key")
    return der[len(prefix):]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("public_pem", type=Path)
    parser.add_argument("--check", type=Path, help="Check an Info.plist against the public key")
    args = parser.parse_args()
    try:
        raw = public_key(args.public_pem)
        pin = base64.b64encode(raw).decode("ascii")
        if args.check:
            info = plistlib.loads(args.check.read_bytes())
            if info.get("HelmUpdatePublicKey") != pin:
                raise ValueError("Missing or different HelmUpdatePublicKey")
        print("HelmUpdatePublicKey", pin)
        print("SHA256(raw public key)", hashlib.sha256(raw).hexdigest())
    except (ValueError, OSError, plistlib.InvalidFileException) as error:
        parser.error(str(error))
