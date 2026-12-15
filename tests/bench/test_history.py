"""Run with python3 tests/bench/test_history.py."""
import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tarfile
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

import history

sys.path.insert(0, str(history.REPO / 'tools'))
import perf_history  # noqa: E402

NUMERIC = ''.join(f'{name} 0.01 s check 42\n'
                  for name in ('matmul', 'mandelbrot', 'spectral', 'nbody', 'heat'))
STATS = ('shen-jit: 3 collections, 0.000 s of 0.007 s CPU (0.0%), longest 0.00 ms; semispace 32768 KB\n'
         'shen-jit: peak occupied heap 301 KB: 301 KB small, 0 KB large including spares\n'
         'shen-jit: native code generated: 474 KB total\n'
         'shen-jit: native code: 163 code objects compiled, 1 freed\n')


def release(cache, version, plats, exe=b'binary', stlib=b'stlib!'):
    """Archives of a fake release in the cache, with their SHA256SUMS."""
    folder = cache / f'v{version}'
    folder.mkdir(parents=True)
    sums = []
    for plat in plats:
        name = history.asset(version, plat)
        top = f'shen-jit-{version}-{plat}/'
        ext = '.exe' if plat.startswith('windows') else ''
        files = {top + 'shen-jit' + ext: exe, top + 'shen-jit-stlib' + ext: stlib, top + 'lib/x.shen': b'(x)'}
        if name.endswith('.zip'):
            with zipfile.ZipFile(folder / name, 'w') as z:
                for path, data in files.items():
                    z.writestr(path, data)
        else:
            with tarfile.open(folder / name, 'w:gz') as t:
                for path, data in files.items():
                    info = tarfile.TarInfo(path)
                    info.size, info.mode = len(data), 0o755
                    t.addfile(info, io.BytesIO(data))
        sums.append(f'{hashlib.sha256((folder / name).read_bytes()).hexdigest()}  {name}')
    (folder / 'SHA256SUMS').write_text('\n'.join(sums) + '\n')


class Archives(unittest.TestCase):
    def test_fetch_checks_the_sums(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            release(cache, '0.16', ['macos-arm64'])
            with patch.object(history, 'download', side_effect=AssertionError('fetched')):
                exe = history.executable('0.16', 'macos-arm64', cache)
                self.assertEqual(exe.read_bytes(), b'binary')
                self.assertTrue(os.access(exe, os.X_OK))
                self.assertEqual(exe.with_name('shen-jit-stlib').read_bytes(), b'stlib!')
                with open(cache / 'v0.16' / history.asset('0.16', 'macos-arm64'), 'ab') as f:
                    f.write(b'tampered')
                with self.assertRaisesRegex(ValueError, 'does not match'):
                    history.fetch('0.16', history.asset('0.16', 'macos-arm64'), cache)
                with self.assertRaisesRegex(ValueError, 'does not list'):
                    history.fetch('0.16', history.asset('0.16', 'linux-arm64'), cache)

    def test_fetch_downloads_what_is_missing(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as src:
            release(Path(src), '0.17', ['linux-x86_64'])
            fetched = []

            def download(version, name, dest):
                fetched.append(name)
                dest.write_bytes((Path(src) / f'v{version}' / name).read_bytes())

            with patch.object(history, 'download', download):
                history.fetch('0.17', history.asset('0.17', 'linux-x86_64'), Path(tmp))
                history.fetch('0.17', history.asset('0.17', 'linux-x86_64'), Path(tmp))
            self.assertEqual(fetched, ['SHA256SUMS', 'shen-jit-0.17-linux-x86_64.tar.gz'])

    def test_unpack_refuses_paths_outside(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / 'bad.tar.gz'
            with tarfile.open(bad, 'w:gz') as t:
                info = tarfile.TarInfo('../escape')
                t.addfile(info, io.BytesIO(b''))
            with self.assertRaisesRegex(ValueError, 'unexpected member'):
                history.unpack(bad, Path(tmp) / 'out')

    def test_sizes(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache, out = Path(tmp) / 'cache', Path(tmp) / 'sizes.json'
            release(cache, '0.16', history.PLATFORMS, exe=b'x' * 10)
            release(cache, '0.17', history.PLATFORMS, exe=b'x' * 12)
            out.write_text(json.dumps({'format': 1, 'releases': {'0.9': {'date': None, 'platforms': {}}}}))
            with patch.object(history, 'download', side_effect=AssertionError('fetched')), \
                    patch.object(history, 'tag_date', return_value='2026-12-09'):
                history.sizes(['0.17', '0.16'], cache, out)
            data = json.loads(out.read_text())['releases']
            self.assertEqual(list(data), ['0.9', '0.16', '0.17'])
            self.assertEqual(data['0.17']['platforms']['windows-x86_64']['shen_jit_bytes'], 12)
            self.assertEqual(data['0.16']['platforms']['linux-arm64-static']['stlib_bytes'], 6)


class Measuring(unittest.TestCase):
    def run_history(self, fail=None, rounds=2):
        """history over fake executables: measure records calls, the stats run its stderr."""
        calls = []

        def fake(cmd, cwd, stdin, ok):
            name = Path(cmd[0]).name
            if fail and fail(cmd):
                raise ValueError(f'{cmd} exited 1')
            if cmd[1:2] == ['build']:
                Path(cmd[-1]).write_bytes(b'app' * (2 if Path(cmd[0]).parent.name == 'b' else 1))
            if name.startswith('numeric-'):
                ok(NUMERIC.replace('42', '43') if name == 'numeric-1' else NUMERIC)
            calls.append(cmd)
            return float(len(calls)), 2.0, 3.0

        def stats(cmd, cwd, stdin):
            return {'collections': 3}

        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            a, b = work / 'a' / 'shen-jit', work / 'b' / 'shen-jit'
            for exe in (a, b):
                exe.parent.mkdir()
                exe.write_bytes(b'')
                exe.with_name('shen-jit-stlib').write_bytes(b'')
            with patch.object(history.independent, 'prepare_kernel', return_value={}), \
                    patch.object(history, 'measure', fake), patch.object(history, 'counters', stats):
                results, checks, closed = history.history(
                    [('0.16', a), ('0.17', b), ('0.17 again', b)], work, rounds, work)
        return results, checks, closed, calls

    def test_rounds_rotate(self):
        results, checks, closed, calls = self.run_history()
        startup = [Path(c[0]).parent.name for c in calls if c[1:] == ['eval', '-e', '1']]
        self.assertEqual(startup, ['a', 'b', 'b'] + ['b', 'b', 'a'] + ['b', 'a', 'b'])
        self.assertEqual(len(results['startup']['0.16']['wall_ms']['samples']), 2)
        self.assertEqual(results['startup']['0.16']['counters'], {'collections': 3})
        self.assertNotIn('counters', results['startup']['0.17 again'])
        self.assertNotEqual(checks['0.16'], checks['0.17'])  # Recorded, not fatal.
        self.assertEqual(closed, {'0.16': 3, '0.17': 6, '0.17 again': 6})

    def test_private(self):
        root = Path(history.__file__).resolve().parents[2]
        text = f'{root}/tests/bench/x.shenmod in /bench-work-9/run and {Path.home()}/elsewhere'
        self.assertEqual(history.private(text, ['/bench-work-9']), f'tests/bench/x.shenmod in .../run and ~/elsewhere')

    def test_unavailable(self):
        def fail(cmd):
            return Path(cmd[0]).parent.name == 'a' and ('git' in cmd or cmd[1:2] == ['build'])
        results, _, _, _ = self.run_history(fail)
        self.assertIn('exited 1', results['load git']['0.16']['unavailable'])
        self.assertNotIn(str(Path(tempfile.gettempdir()).resolve()), results['load git']['0.16']['unavailable'])
        self.assertIn('wall_ms', results['load git']['0.17'])
        self.assertEqual(results['run numeric']['0.16'], {'unavailable': 'no closed numeric program'})

    def test_failure_after_warm_up_stops(self):
        seen = []

        def fail(cmd):
            seen.append(cmd)
            return cmd[1:] == ['eval', '-e', '1'] and len([c for c in seen if c[1:] == cmd[1:]]) == 5
        with self.assertRaisesRegex(ValueError, 'exited 1'):
            self.run_history(fail)

    def test_noise(self):
        run = {'repeat': {'label': '0.17 again', 'of': '0.17'}, 'workloads': {
            'w': {'0.17': {'wall_ms': {'median': 100.0}}, '0.17 again': {'wall_ms': {'median': 103.0}}},
            'x': {'0.17': {'unavailable': 'no'}, '0.17 again': {'unavailable': 'no'}}}}
        self.assertAlmostEqual(perf_history.run_noise(run, 'w', 'wall_ms'), 0.03)
        self.assertIsNone(perf_history.run_noise(run, 'x', 'wall_ms'))

    @unittest.skipUnless(hasattr(os, 'wait4'), 'requires wait4')
    def test_counters_parse(self):
        cmd = [sys.executable, '-c', f'import sys; sys.stderr.write({STATS!r})']
        self.assertEqual(history.counters(cmd, None, ''),
                         {'collections': 3, 'peak_heap_kb': 301, 'native_code_kb': 474, 'code_objects': 163})


def cell(wall, rss=9.5, counters=None):
    c = {'wall_ms': {'median': wall, 'samples': [wall]}, 'cpu_ms': {'median': 2.0, 'samples': [2.0]},
         'peak_rss_mib': {'median': rss, 'samples': [rss]}}
    if counters is not None:
        c['counters'] = counters
    return c


def run(date, series, walls, again, refs=(), git_from='0.17', name='M3'):
    """A run over the releases in walls, {version: startup's wall time}, whose newest ran again at
    again times its time; load git, from git_from on, takes 1.1 times startup's time."""
    versions = list(walls)
    newest = versions[-1]
    startup = {v: cell(w, counters={'collections': 0} if v == '0.16' else {}) for v, w in walls.items()}
    startup[newest + ' again'] = cell(walls[newest] * again)
    git = {v: (cell(w * 1.1) if history.version_key(v) >= history.version_key(git_from)
               else {'unavailable': 'exited 1'}) for v, w in walls.items()}
    git[newest + ' again'] = cell(walls[newest] * 1.1 * again)
    return {'format': 1, 'date': date, 'kind': 'append' if refs else 'full', 'series': series,
            'references': list(refs),
            'machine': {'name': name, 'cpu': 'Apple M3 Max', 'os': 'macOS 15.6', 'platform': 'macos-arm64'},
            'harness': {'sha256': 'ab' * 32, 'kernel': '43.7', 'rounds': 7}, 'memory': 'peak resident set',
            'releases': [{'version': v, 'kernel': '43.7', 'bytes': 1849056, 'closed_bytes': None,
                          'numeric_checks': None} for v in versions],
            'repeat': {'label': newest + ' again', 'of': newest},
            'workloads': {'startup': startup, 'load git': git}}


class Series(unittest.TestCase):
    full = run('2026-12-14', '2026-12-14', {'0.16': 3.25, '0.17': 3.25}, 1.02)
    # Everything 10% slower than on record, which scaling through 0.17 takes out.
    added = run('2026-12-20', '2026-12-14', {'0.16': 3.575, '0.17': 3.575, '0.18': 3.3}, 1.01, ('0.17', '0.16'))

    def test_order(self):
        self.assertEqual(sorted(['2026-12-14-2', '2026-12-20', '2026-12-14'], key=perf_history.run_order),
                         ['2026-12-14', '2026-12-14-2', '2026-12-20'])
        self.assertEqual(history.run_id([], '2026-12-14'), '2026-12-14')
        self.assertEqual(history.run_id([({}, '2026-12-14'), ({}, '2026-12-14-2')], '2026-12-14'), '2026-12-14-3')

    def test_files(self):
        full = dict(self.full, id='2026-12-14')
        added = dict(self.added, id='2026-12-20', check={'startup': {'wall_ms': {'0.16': 0.0}}})
        files = {**perf_history.run_files(full), **perf_history.run_files(added)}
        self.assertEqual(sorted(files), ['2026-12-14/0.16.json', '2026-12-14/0.17.json', '2026-12-14/0.18.json'])
        self.assertNotIn('again', files['2026-12-14/0.16.json'])
        self.assertEqual(files['2026-12-14/0.17.json']['again']['of'], '0.17')
        self.assertEqual(sorted(files['2026-12-14/0.18.json']['beside']), ['0.16', '0.17'])
        text = perf_history.dumps(files['2026-12-14/0.18.json'])
        self.assertIn('"samples": [3.3]', text)
        with tempfile.TemporaryDirectory() as tmp:
            for name, doc in files.items():
                Path(tmp, name).parent.mkdir(exist_ok=True)
                Path(tmp, name).write_text(perf_history.dumps(doc))
            runs = perf_history.runs_of(tmp)
        self.assertEqual([rid for _, rid in runs], ['2026-12-14', '2026-12-20'])
        for (back, _), was in zip(runs, (full, added)):
            for key in ('kind', 'series', 'references', 'repeat', 'workloads', 'releases'):
                self.assertEqual(back[key], was[key], key)
        self.assertEqual(runs[1][0]['check'], added['check'])

    def test_scaled(self):
        merged = perf_history.series([(self.full, '2026-12-14.json'), (self.added, '2026-12-20.json')])
        self.assertEqual([r['version'] for r in merged['releases']], ['0.16', '0.17', '0.18'])
        startup = merged['workloads']['startup']
        self.assertEqual(startup['0.16']['wall_ms']['median'], 3.25)  # On record, not the added run's.
        self.assertAlmostEqual(startup['0.18']['wall_ms']['median'], 3.0)
        self.assertAlmostEqual(startup['0.18']['wall_ms']['samples'][0], 3.0)
        self.assertEqual(startup['0.18']['peak_rss_mib']['median'], 9.5)
        self.assertAlmostEqual(merged['noise_by']['startup']['wall_ms'], 0.02)
        self.assertEqual(perf_history.drift(merged, self.added), [])
        self.assertEqual([(r['date'], vs) for r, vs in merged['added']], [('2026-12-20', ['0.18'])])

    def test_latest_series(self):
        older = run('2026-12-01', '2026-12-01', {'0.16': 9.0, '0.17': 9.0}, 1.0)
        merged = perf_history.series([(older, '2026-12-01.json'), (self.full, '2026-12-14.json'),
                                      (self.added, '2026-12-20.json')])
        self.assertEqual(merged['workloads']['startup']['0.17']['wall_ms']['median'], 3.25)
        merged = perf_history.series([(self.full, '2026-12-14.json'), (older, '2026-12-20.json')])
        self.assertEqual(merged['workloads']['startup']['0.17']['wall_ms']['median'], 9.0)

    def test_drift(self):
        merged = perf_history.series([(self.full, '2026-12-14.json')])
        moved = run('2026-12-20', '2026-12-14', {'0.16': 3.0, '0.17': 3.575, '0.18': 3.3}, 1.01, ('0.17', '0.16'))
        problems = perf_history.drift(merged, moved)
        self.assertEqual(len(problems), 1)
        self.assertIn('startup, wall_ms of 0.16: \u221216.1% from its record after scaling', problems[0])
        counted = run('2026-12-20', '2026-12-14', {'0.16': 3.575, '0.17': 3.575, '0.18': 3.3}, 1.01,
                      ('0.17', '0.16'))
        counted['workloads']['startup']['0.16']['counters'] = {'collections': 1}
        self.assertEqual(perf_history.drift(merged, counted), ['startup, collections in 0.16: 1 now, 0 on record'])
        # Memory's outliers move its median, not its floor, which is what is compared.
        busy = run('2026-12-20', '2026-12-14', {'0.16': 3.575, '0.17': 3.575, '0.18': 3.3}, 1.01, ('0.17', '0.16'))
        busy['workloads']['startup']['0.16']['peak_rss_mib'] = {'median': 11.0, 'samples': [9.5, 11.0, 12.0]}
        self.assertEqual(perf_history.drift(merged, busy), [])
        busy['workloads']['startup']['0.16']['peak_rss_mib']['samples'][0] = 10.5
        self.assertIn('smallest samples', perf_history.drift(merged, busy)[0])
        lost = run('2026-12-20', '2026-12-14', {'0.16': 3.575, '0.17': 3.575, '0.18': 3.3}, 1.01,
                   ('0.17', '0.16'), git_from='0.18')
        self.assertEqual(perf_history.drift(merged, lost),
                         ['load git in 0.17: unavailable now, available on record'])

    def test_plan(self):
        merged = perf_history.series([(self.full, '2026-12-14.json')])
        harness = merged['harness']['sha256']
        self.assertEqual(history.plan(None, ['0.16', '0.17'], False, harness, '43.7'),
                         ('full', ['0.16', '0.17'], []))
        self.assertEqual(history.plan(merged, ['0.16', '0.17'], False, harness, '43.7'), ('none', [], []))
        self.assertEqual(history.plan(merged, ['0.15', '0.16', '0.17', '0.18'], False, harness, '43.7'),
                         ('append', ['0.17', '0.16'], ['0.15', '0.18']))
        self.assertEqual(history.plan(merged, ['0.16', '0.18'], True, harness, '43.7'),
                         ('full', ['0.16', '0.18'], []))
        with self.assertRaisesRegex(ValueError, 'FULL=1'):
            history.plan(merged, ['0.18'], False, 'cd' * 32, '43.7')
        with self.assertRaisesRegex(ValueError, 'FULL=1'):
            history.plan(merged, ['0.18'], False, harness, '43.8')


class Measure(unittest.TestCase):
    """measure itself, with the archives and the timing stood in for."""

    def measure(self, tmp, versions, source):
        exe = Path(tmp, 'shen-jit')
        exe.write_bytes(b'binary')

        def fake(entries, kernel, rounds, work):
            labels = [label for label, _ in entries]
            return ({name: {label: row[label] for label in labels} for name, row in source['workloads'].items()},
                    {}, {})
        args = SimpleNamespace(versions=versions, machine='M3', full=False, rounds=7, kernel=Path(tmp),
                               cache=Path(tmp, 'cache'), dir=Path(tmp, 'runs'))
        Path(tmp, 'cache').mkdir(exist_ok=True)
        with patch.object(history, 'executable', lambda v, plat, cache: exe), \
                patch.object(history, 'kernel_of', lambda exe, work: '43.7'), \
                patch.object(history, 'read_kernel_version', lambda kernel: '43.7'), \
                patch.object(history, 'host_platform', lambda: 'macos-arm64'), \
                patch.object(history, 'history', fake), \
                patch('sys.stdout', io.StringIO()), patch('sys.stderr', io.StringIO()):
            history.measure_command(args)

    def test_append(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp, 'runs', 'm3-macos-arm64')
            full = dict(Series.full, id='2026-12-14', harness=dict(Series.full['harness'], sha256=history.harness_hash()))
            for name, doc in perf_history.run_files(full).items():
                (folder / name).parent.mkdir(parents=True, exist_ok=True)
                (folder / name).write_text(perf_history.dumps(doc))
            before = {p: p.read_text() for p in folder.rglob('*.json')}
            # Everything slower than on record except 0.16, beyond the tolerance after scaling.
            drifted = run('2026-12-20', '2026-12-14', {'0.16': 3.0, '0.17': 3.575, '0.18': 3.3}, 1.01)
            with self.assertRaisesRegex(ValueError, 'FULL=1'):
                self.measure(tmp, ['0.16', '0.17', '0.18'], drifted)
            self.assertEqual({p: p.read_text() for p in folder.rglob('*.json')}, before)
            self.assertEqual(len(list(Path(tmp, 'cache').glob('rejected-*.json'))), 1)
            self.measure(tmp, ['0.16', '0.17', '0.18'], Series.added)
            added = sorted(p.relative_to(folder).as_posix() for p in folder.rglob('*.json'))
            self.assertEqual(added, ['2026-12-14/0.16.json', '2026-12-14/0.17.json', '2026-12-14/0.18.json'])
            self.assertEqual({p: p.read_text() for p in before}, before)  # The record is untouched.
            doc = json.loads((folder / '2026-12-14/0.18.json').read_text())
            self.assertEqual((doc['run']['kind'], doc['run']['series'], doc['run']['references']),
                             ('append', '2026-12-14', ['0.17', '0.16']))
            self.assertEqual(sorted(doc['beside']), ['0.16', '0.17'])
            merged = perf_history.series(perf_history.runs_of(str(folder)))
            self.assertAlmostEqual(merged['workloads']['startup']['0.18']['wall_ms']['median'], 3.0)
            self.measure(tmp, ['0.16', '0.17', '0.18'], Series.added)  # Nothing is missing now.
            self.assertEqual(len(list(folder.rglob('*.json'))), 3)


class Page(unittest.TestCase):
    def test_render(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp)
            machine = data / 'runs' / 'm3-macos-arm64'
            older = run('2026-12-01', '2026-12-01', {'0.16': 9.0, '0.17': 9.0}, 1.0)
            for r in (older, Series.full, Series.added):
                for name, doc in perf_history.run_files(dict(r, id=r['date'])).items():
                    (machine / name).parent.mkdir(parents=True, exist_ok=True)
                    (machine / name).write_text(perf_history.dumps(doc))
            (data / 'sizes.json').write_text(json.dumps({'format': 1, 'releases': {
                '0.16': {'date': None, 'platforms': {'macos-arm64': {'shen_jit_bytes': 1849056}}},
                '0.17': {'date': None, 'platforms': {'macos-arm64': {'shen_jit_bytes': 1806193},
                                                     'windows-x86_64': {'shen_jit_bytes': 2000000}}}}}))
            out = data / 'out'
            out.mkdir()
            (out / 'old.svg').write_text('<svg/>')
            page_path = data / 'page.md'
            with patch.object(perf_history, 'DATA', str(data)), patch.object(perf_history, 'OUT', str(out)), \
                    patch.object(perf_history, 'PAGE', str(page_path)):
                files = perf_history.render()
                perf_history.write(files)
                charts = sorted(p.name for p in out.iterdir())
                page = files[str(out / 'machines.md')]
                sizes = files[str(out / 'size.md')]
                page_path.write_text('# P\n\n' + perf_history.include_block('size.md'))
                self.assertEqual(len(perf_history.check(files)), 1)  # machines.md is not named.
                page_path.write_text(page_path.read_text() + perf_history.include_block('machines.md'))
                self.assertEqual(perf_history.check(files), [])
        self.assertEqual(charts, ['explore.html', 'm3-macos-arm64.html', 'machines.md', 'size.md', 'size.svg'])
        self.assertIn('```chart\n', sizes)
        self.assertNotIn('## ', sizes)
        self.assertIn('### M3, macOS arm64, 2026-12-14 to 2026-12-20', page)
        self.assertNotIn('2026-12-01', page)  # The later series replaces it.
        self.assertIn('Releases 0.16 and 0.17 ran together on 2026-12-14', page)
        self.assertIn('A later run added 0.18 on 2026-12-20, beside 0.17 and 0.16, on record: its timings are '
                      'scaled by how it measured 0.17 against its record, and it was kept because 0.16 then', page)
        self.assertIn('```chart\n', page)
        self.assertIn('so is how far the release it was checked by moved.', page)
        self.assertIn('perf-history/runs/m3-macos-arm64)', page)
        self.assertIn('load git in 0.16', page)
        size = files[str(out / 'size.svg')]
        self.assertIn('>Windows x86-64</text>', size)
        self.assertIn('1.81 MB', size)
        self.assertIn('<title>0.16: 1.85 MB, +2.4% from 0.17</title>', size)
        self.assertIn('\u22122.3% since 0.16', size)
        app = files[str(out / 'm3-macos-arm64.html')]
        self.assertIn('<div class="perf-static">', app)
        self.assertIn('>load git</text>', app)
        self.assertIn('3.00 ms', app)
        self.assertIn('releases range from 100% to 108% of 0.18.', app)
        self.assertIn('releases differ from 0.18 by less than 0.5%.', app)
        runs = json.loads(app.split('class="perf-data">')[1].split('</script>')[0])
        self.assertEqual(runs['versions'], ['0.16', '0.17', '0.18'])
        self.assertEqual([m[0] for m in runs['measures']], ['wall_ms', 'cpu_ms', 'peak_rss_mib', 'collections'])
        self.assertEqual(runs['measures'][2][1], 'Peak resident set')
        startup = runs['workloads'][0]
        self.assertEqual(startup['runs']['wall_ms'], {'0.16': [3.25], '0.17': [3.25], '0.18': [3.0]})
        self.assertEqual(startup['runs']['collections'], {'0.16': [0]})
        self.assertEqual(startup['noise']['wall_ms'], 0.02)
        self.assertNotIn('0.16', runs['workloads'][1]['runs']['wall_ms'])  # load git is unavailable.
        explore = files[str(out / 'explore.html')]
        self.assertTrue(explore.startswith('<script>\n') and 'perf-app' in explore)

    def test_recorded_data_renders(self):
        """The committed data renders, and the page includes each section it gives."""
        self.assertEqual(perf_history.check(perf_history.render()), [])


if __name__ == '__main__':
    unittest.main()
