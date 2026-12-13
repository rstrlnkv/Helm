"""Race two producers against a temporary bare Git remote. No external traffic."""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

script = Path(__file__).with_name('release-number.py').resolve()
with tempfile.TemporaryDirectory() as work:
    os.chdir(work)
    os.environ.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM='1',
                      GIT_AUTHOR_NAME='Fixture', GIT_AUTHOR_EMAIL='fixture@example.invalid',
                      GIT_COMMITTER_NAME='Fixture', GIT_COMMITTER_EMAIL='fixture@example.invalid')
    remote = str(Path(work) / 'fixture.git')

    def git(*args):
        subprocess.run(['git', *args], check=True)

    git('init', '-q', '--bare', remote)
    git('init', '-q', '-b', 'release-registry', 'source')
    os.chdir('source')
    ledger = Path('helm/reservations.jsonl')
    ledger.parent.mkdir()
    ledger.write_text(json.dumps(dict(family='com.helm.app', kind='floor', number=2191)) + '\n')
    git('add', '.')
    git('commit', '-qm', 'Fixture')
    git('push', '-q', remote, 'release-registry')

    def start(request, channel, count='1', *extra):
        return subprocess.Popen([sys.executable, str(script), remote, request, '0.12.0', channel, count, *extra],
                                stdout=subprocess.PIPE, text=True)

    assert start('a', 'DEV', '1', '--expected-source', 'a' * 40).wait() != 0
    jobs = [start('a', 'DEV'), start('b', 'BETA')]
    numbers = sorted(int(job.communicate()[0]) for job in jobs)
    assert numbers == [2192, 2193] and all(job.returncode == 0 for job in jobs)
    assert start('a', 'DEV').wait() != 0
    assert start('c', 'STABLE', '5000').wait() != 0
    assert start('c', 'STABLE').communicate()[0].strip() == '2194'
    ledger.write_text('broken\n')
    assert start('d', 'DEV').wait() != 0
    git('commit', '-qam', 'Broken fixture')
    git('pull', '-q', '--strategy=ours', '--no-rebase', remote, 'release-registry')
    git('push', '-q', remote, 'release-registry')
    count = subprocess.check_output(['git', 'rev-list', '--count', 'HEAD'], text=True).strip()
    assert start('e', 'DEV', count).wait() != 0
    print('PASS concurrent reservations, spent requests, source checks and invalid history')
