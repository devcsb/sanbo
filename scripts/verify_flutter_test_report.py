#!/usr/bin/env python3
"""Reject interrupted Flutter runs even when the command exits with zero."""

import json
from pathlib import Path
import sys


def verify(lines):
    started = set()
    finished = set()
    completed = False
    executed = 0
    for line in lines:
        if not line.strip():
            continue
        event = json.loads(line)
        if not isinstance(event, dict) or completed:
            raise ValueError('invalid event sequence')
        kind = event.get('type')
        if kind == 'testStart':
            test = event.get('test')
            test_id = test.get('id') if isinstance(test, dict) else None
            if type(test_id) is not int or test_id in started:
                raise ValueError('invalid test start')
            started.add(test_id)
        elif kind == 'testDone':
            test_id = event.get('testID')
            if (type(test_id) is not int or test_id not in started
                    or test_id in finished or event.get('result') != 'success'):
                raise ValueError('failed or unmatched test completion')
            finished.add(test_id)
            if event.get('skipped') is False and event.get('hidden') is False:
                executed += 1
        elif kind == 'error':
            raise ValueError('reported test error')
        elif kind == 'done':
            if event.get('success') is not True or started != finished:
                raise ValueError('test run did not finish successfully')
            completed = True
    if not completed or executed == 0:
        raise ValueError('missing completed test run')
    return executed


def main():
    if len(sys.argv) != 2:
        print('usage: verify_flutter_test_report.py REPORT', file=sys.stderr)
        return 2
    try:
        with Path(sys.argv[1]).open(encoding='utf-8') as report:
            count = verify(report)
    except (OSError, ValueError):
        print('Flutter test report is incomplete or unsuccessful', file=sys.stderr)
        return 1
    print(f'Flutter test completion verified: {count} executed tests')
    return 0


if __name__ == '__main__':
    sys.exit(main())
