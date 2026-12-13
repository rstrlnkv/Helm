"""Consume one distribution number by appending to the release host's Git register."""
import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path

REF = 'refs/heads/release-registry'
FAMILY = 'com.helm.app'
LEDGER = 'helm/reservations.jsonl'


def git(*args, cwd=None):
    return subprocess.check_output(['git', *args], cwd=cwd, text=True).strip()


def allocate(remote, request, version, channel, count, expected_source=None):
    if not remote.startswith('https://') and not Path(remote).is_absolute():
        raise ValueError('Expected an HTTPS remote or an absolute fixture path')
    if not re.fullmatch(r'[A-Za-z0-9._-]{1,100}', request) or count < 1:
        raise ValueError('Invalid request ID or Git count')
    if not re.fullmatch(r'(?:0|[1-9][0-9]*)(?:[.](?:0|[1-9][0-9]*)){2}', version):
        raise ValueError('Invalid version')
    if git('status', '--porcelain') or git('rev-parse', '--is-shallow-repository') != 'false':
        raise ValueError('A clean complete release checkout is required')
    source = git('rev-parse', 'HEAD')
    if expected_source is not None and source != expected_source:
        raise ValueError('Source changed before reservation')
    if int(git('--no-replace-objects', 'rev-list', '--count', 'HEAD')) != count:
        raise ValueError('Source history changed')
    for _ in range(5):
        with tempfile.TemporaryDirectory() as work:
            git('clone', '-q', '--single-branch', '--no-tags', '-b', 'release-registry', '--', remote, work)
            parent = git('rev-parse', 'HEAD', cwd=work)
            path = Path(work) / LEDGER
            if path.resolve() != Path(work).resolve() / LEDGER:
                raise ValueError('Unexpected register path')
            raw = path.read_text()
            if not raw.endswith('\n'):
                raise ValueError('Incomplete register')
            rows = [json.loads(line) for line in raw.splitlines()]
            if not rows or rows[0].get('kind') != 'floor':
                raise ValueError('Unknown floor')
            high, requests = 0, set()
            for index, row in enumerate(rows):
                number = row['number']
                if (row['family'] != FAMILY or type(number) is not int or number <= high
                        or (index and row['kind'] != 'reserved')):
                    raise ValueError('Invalid register history')
                if index:
                    if row['request'] in requests:
                        raise ValueError('Duplicate request')
                    requests.add(row['request'])
                high = number
            if request in requests:
                raise ValueError('Request already spent. Inspect the register before retrying.')
            number = max(high + 1, count)
            if number > 2**63 - 1:
                raise ValueError('Build number exhausted')
            record = dict(family=FAMILY, kind='reserved', number=number, request=request,
                          source=source, version=version, channel=channel)
            with path.open('a') as stream:
                stream.write(json.dumps(record, sort_keys=True) + '\n')
            git('add', '--', LEDGER, cwd=work)
            git('commit', '-qm', f'Reserve Helm {version} {channel} {number}', cwd=work)
            head = git('rev-parse', 'HEAD', cwd=work)
            result = subprocess.run(['git', 'push', '-q', 'origin', 'HEAD:' + REF], cwd=work)
            live = git('ls-remote', '--exit-code', 'origin', REF, cwd=work).split()[0]
            if result.returncode == 0:
                if live != head:
                    git('fetch', '-q', 'origin', REF, cwd=work)
                    git('merge-base', '--is-ancestor', head, 'FETCH_HEAD', cwd=work)
                return number
            if live == parent:
                raise ValueError('Reservation refused')
    raise ValueError('Concurrent registry updates. Check request status.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('remote')
    parser.add_argument('request')
    parser.add_argument('version')
    parser.add_argument('channel', choices=['DEV', 'BETA', 'STABLE'])
    parser.add_argument('count', type=int)
    parser.add_argument('--expected-source')
    args = parser.parse_args()
    try:
        print(allocate(**vars(args)))
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
