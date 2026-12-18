"""Validate the independent observer's encoder without issuing any signature."""
import base64
import hashlib
from pathlib import Path
import runpy
import unittest

module = runpy.run_path(str(Path(__file__).with_name('rc-observation.py')))
observation, encode = module['observation'], module['encode']


class ObservationTests(unittest.TestCase):
    record = dict(schema=1, family='com.helm.app', platform='macos', repository='rstrlnkv/Helm',
                  candidate='a' * 64, sha256='b' * 64, issued=100, expires=200)

    def line(self, raw):
        return b'release-status-v1 ' + base64.b64encode(raw) + b' ' + base64.b64encode(bytes(64))

    def test_exact_client_digest_and_independent_time(self):
        raw = encode(self.record)
        self.assertEqual(observation(self.line(raw), 120),
                         encode(dict(purpose='com.helm.app.status-head.v1', readAt=120,
                                     candidate='a' * 64, sha256='b' * 64,
                                     statusDigest=hashlib.sha256(raw).hexdigest())))

    def test_refuse_malformed_unrelated_and_expired_inputs(self):
        raw = encode(self.record)
        for bad in [raw + b' ', b'{"schema":1,' + raw[1:],
                    encode(dict(self.record, repository='other/Helm')),
                    encode(dict(self.record, platform='android'))]:
            with self.assertRaises(ValueError):
                observation(self.line(bad), 120)
        for stamp in [99, 200]:
            with self.assertRaises(ValueError):
                observation(self.line(raw), stamp)
        with self.assertRaises(ValueError):
            observation(self.line(raw) + b'\n', 120)


if __name__ == '__main__':
    unittest.main()
