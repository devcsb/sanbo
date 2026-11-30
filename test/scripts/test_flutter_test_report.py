import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SPEC = importlib.util.spec_from_file_location(
    'verify_flutter_test_report',
    Path(__file__).resolve().parents[2] / 'scripts/verify_flutter_test_report.py',
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


def start(test_id=1):
    return {'type': 'testStart', 'test': {'id': test_id}}


def end(test_id=1, **extra):
    return {'type': 'testDone', 'testID': test_id, 'result': 'success',
            'skipped': False, 'hidden': False, **extra}


DONE = {'type': 'done', 'success': True}


class FlutterTestReportTest(unittest.TestCase):
    def verify(self, events):
        return MODULE.verify(io.StringIO(''.join(json.dumps(e) + '\n' for e in events)))

    def test_normal_with_hidden_load_and_skip(self):
        self.assertEqual(self.verify([
            start(0), end(0, hidden=True), start(), end(),
            start(2), end(2, skipped=True), DONE,
        ]), 1)

    def test_empty_or_only_loading_is_not_success(self):
        for events in [[], [DONE], [start(), end(hidden=True), DONE],
                       [start(), end(skipped=True), DONE]]:
            with self.subTest(events=events), self.assertRaises(ValueError):
                self.verify(events)

    def test_incomplete_or_unsuccessful_done(self):
        for final in [[], [{'type': 'done', 'success': None}],
                      [{'type': 'done', 'success': False}],
                      [{'type': 'done', 'success': 1}]]:
            with self.subTest(final=final), self.assertRaises(ValueError):
                self.verify([start(), end(), *final])

    def test_unfinished_or_failed_test(self):
        for events in [[start(), DONE], [start(), end(result='error'), DONE],
                       [start(), end(), start(2), DONE],
                       [start(), {'type': 'error'}, end(), DONE]]:
            with self.subTest(events=events), self.assertRaises(ValueError):
                self.verify(events)

    def test_truncated_json(self):
        with self.assertRaises(ValueError):
            MODULE.verify(io.StringIO('{"type":"done"'))

    def test_duplicate_or_unknown_test_completion(self):
        for events in [[start(), end(), end(), DONE],
                       [end(), DONE], [start(), start(), end(), DONE]]:
            with self.subTest(events=events), self.assertRaises(ValueError):
                self.verify(events)

    def test_events_after_done_are_not_accepted(self):
        with self.assertRaises(ValueError):
            self.verify([start(), end(), DONE, {'type': 'error'}])

    def test_cli_requires_a_completed_run(self):
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / 'report.json'
            for events, code in [([start(), end()], 1),
                                 ([start(), end(), DONE], 0)]:
                report.write_text(''.join(json.dumps(e) + '\n' for e in events))
                result = subprocess.run(
                    [sys.executable, str(SPEC.origin), str(report)],
                    capture_output=True, text=True, check=False,
                )
                self.assertEqual(result.returncode, code, result.stderr)

    def test_quality_gate_rejects_zero_exit_without_completed_tests(self):
        project = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'scripts').mkdir()
            (root / 'test/scripts').mkdir(parents=True)
            (root / 'test/scripts/test_fixture.py').write_text(
                'import unittest\nclass Fixture(unittest.TestCase):\n'
                '    def test_fixture(self): pass\n'
            )
            (root / 'bin').mkdir()
            for name in ['run_quality_loop.sh', 'verify_flutter_test_report.py']:
                shutil.copyfile(project / 'scripts' / name, root / 'scripts' / name)
            (root / 'scripts/verify_prd_trd.py').write_text('pass\n')
            flutter = root / 'bin/flutter'
            flutter.write_text(
                '#!/usr/bin/env python3\nimport os, pathlib, sys\n'
                'for arg in sys.argv:\n'
                '    if arg.startswith("--file-reporter=json:"):\n'
                '        pathlib.Path(arg.split("json:", 1)[1]).write_text(os.environ["REPORT_FIXTURE"])\n'
            )
            flutter.chmod(0o755)
            for args in [('init', '--quiet'), ('add', '.'),
                         ('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                          '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null',
                          'commit', '--quiet', '-m', 'fixture')]:
                subprocess.run(['git', '-C', str(root), *args], check=True,
                               capture_output=True)
            env = {**os.environ, 'PATH': str(root / 'bin') + os.pathsep + os.environ['PATH'],
                   'QUALITY_BASE_REF': 'HEAD'}
            for events, code in [([start(), end()], 1), ([start(), end(), DONE], 0)]:
                env['REPORT_FIXTURE'] = ''.join(json.dumps(e) + '\n' for e in events)
                result = subprocess.run(['bash', 'scripts/run_quality_loop.sh'],
                                        cwd=root, env=env, capture_output=True,
                                        text=True, timeout=15, check=False)
                self.assertEqual(result.returncode, code, result.stdout + result.stderr)
                self.assertEqual('[quality] PASS' in result.stdout, code == 0)
