"""Prepare the observer's signing input from its own authenticated active status.

Run on the independent observer with a freshly read authoritative client status
and the trusted time of that read. This encoder has no signing authority.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import sys


def encode(value):
    return json.dumps(value, sort_keys=True, separators=(',', ':'), allow_nan=False).encode('ascii')


def observation(line, read_at):
    if len(line) > 8192 or read_at <= 0:
        raise ValueError('Invalid observation')
    prefix, message, signature = line.split(b' ')
    payload = base64.b64decode(message, validate=True)
    proof = base64.b64decode(signature, validate=True)
    record = json.loads(payload)
    if (prefix != b'release-status-v1' or base64.b64encode(payload) != message
            or len(proof) != 64 or base64.b64encode(proof) != signature
            or encode(record) != payload or record['schema'] != 1
            or record['family'] != 'com.helm.app' or record['platform'] != 'macos'
            or record['repository'] != 'rstrlnkv/Helm'
            or not record['issued'] <= read_at < record['expires']
            or not all(re.fullmatch('[a-f0-9]{64}', record[k]) for k in ('candidate', 'sha256'))):
        raise ValueError('Invalid active status')
    return encode(dict(purpose='com.helm.app.status-head.v1', readAt=read_at,
                       statusDigest=hashlib.sha256(payload).hexdigest(),
                       candidate=record['candidate'], sha256=record['sha256']))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('active', type=Path)
    parser.add_argument('--read-at', type=int, required=True)
    args = parser.parse_args()
    with args.active.open('rb') as stream:
        sys.stdout.buffer.write(observation(stream.read(8193), args.read_at))
