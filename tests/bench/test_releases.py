"""Run with python3 tests/bench/test_releases.py."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import releases


NUMERIC = ''.join(f'{name} 0.01 s check 42\n'
                  for name in ('matmul', 'mandelbrot', 'spectral', 'nbody', 'heat'))


class Comparison(unittest.TestCase):
    @unittest.skipUnless(hasattr(releases.os, 'wait4'), 'requires wait4')
    def test_measure(self):
        cmd = [sys.executable, '-c', 'print(input() * 100000)']
        row = releases.measure(cmd, None, 'x\n', lambda s: len(s) == 100001)
        self.assertTrue(all(x >= 0 for x in row))
        with self.assertRaisesRegex(ValueError, 'output check'):
            releases.measure(cmd, None, 'x\n', lambda s: False)
        with self.assertRaisesRegex(ValueError, 'exited 3'):
            releases.measure([sys.executable, '-c', 'raise SystemExit(3)'], None, '', lambda s: True)

    @unittest.skipUnless(hasattr(releases.os, 'wait4'), 'requires wait4')
    def test_peak_is_the_child_s(self):
        """Linux starts a child's peak from the process that forks it: 64 MiB held here must not
        show in what /bin/true reports."""
        held = bytearray(b'\1') * (64 << 20)
        rss = releases.measure(['true'], None, '', lambda s: True)[2]
        self.assertLess(rss, 16, f'{rss:.1f} MiB while this process holds {len(held) >> 20} MiB')

    def test_numeric(self):
        self.assertEqual(releases.checks(NUMERIC), ['42'] * 5)
        for bad in ('', NUMERIC * 2, NUMERIC.replace('42', 'nan'), NUMERIC.replace('heat', 'other')):
            with self.assertRaises(ValueError):
                releases.checks(bad)

    def test_paired_runs(self):
        bins = [__file__, releases.__file__]
        order = []
        candidate = NUMERIC

        def fake(cmd, cwd, stdin, ok):
            if cmd[1:2] == ['build']:
                Path(cmd[-1]).write_bytes(b'app')
            if Path(cmd[0]).name.startswith('numeric-'):
                ok(candidate if Path(cmd[0]).name == 'numeric-1' else NUMERIC)
            if cmd[1:] == ['eval', '-e', '1']:
                order.append(cmd[0])
            return len(order), 2, 3

        with tempfile.TemporaryDirectory() as tmp, \
                patch.object(releases.independent, 'prepare_kernel', return_value={b: b for b in bins}), \
                patch.object(releases, 'measure', fake):
            report = releases.compare(bins, Path(tmp), 2, Path(tmp))
            self.assertEqual(order, bins[::-1] + bins + bins[::-1])
            candidate = NUMERIC.replace('42', '43')
            with self.assertRaisesRegex(ValueError, 'numeric results changed'):
                releases.compare(bins, Path(tmp), 1, Path(tmp))
        rows = json.loads(json.dumps(report))['workloads']['startup']
        self.assertEqual(rows[0]['wall_ms'], {'samples': [3, 6], 'median': 4.5})
        self.assertEqual(rows[1]['wall_ms']['samples'], [4, 5])
        self.assertEqual([b['closed_bytes'] for b in report['binaries']], [3, 3])


if __name__ == '__main__':
    unittest.main()
