#!/usr/bin/env python3
"""Run each checked upstream configuration on a pinned native validator."""
import argparse
import json
import os
import pathlib
import re
import signal
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument('checkout', type=pathlib.Path)
parser.add_argument('validator', type=pathlib.Path)
parser.add_argument('output', type=pathlib.Path)
parser.add_argument('--ids', nargs='*')
parser.add_argument('--rss-gib', type=int, default=32)
parser.add_argument('--minimum-limit', type=int, default=0)
parser.add_argument('--comparison', choices=['exact','default'], default='exact')
parser.add_argument('--binary-revision', help='Pinned source revision of an unchanged executable')
parser.add_argument('--prefix', action='store_true')
args = parser.parse_args()
root = args.checkout.resolve()
validator = args.validator.resolve()
manifest = json.loads((root / 'Examples/Verification/FiniteGraph/cases.json').read_text())['cases']
revision = args.binary_revision or subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
args.output.parent.mkdir(parents=True, exist_ok=True)
previous = {row['id']: row for row in map(json.loads, args.output.read_text().splitlines()) if row['revision'] == revision and row['status'] == 'ok'} if args.output.exists() else {}

def stop(process):
    if process.poll() is None:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()


def run(command, timeout):
    start = time.monotonic()
    with tempfile.TemporaryFile(mode='w+') as output:
        process = subprocess.Popen(command, cwd=root / 'Examples', stdout=output, stderr=subprocess.STDOUT, text=True, start_new_session=True)
        reason = None
        try:
            while process.poll() is None:
                if time.monotonic() - start > timeout:
                    reason = 'manifest timeout'; stop(process); break
                rss = subprocess.run(['ps', '-o', 'rss=', '-p', str(process.pid)], capture_output=True, text=True)
                if rss.returncode == 0 and rss.stdout.strip() and int(rss.stdout) > args.rss_gib * 1024 * 1024:
                    reason = 'resource guard'; stop(process); break
                try:
                    process.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    pass
        finally:
            stop(process)
        output.seek(0)
        return process.returncode, output.read(), reason, round(time.monotonic() - start, 3)


def evaluate(case):
    cid = case['id']; limit = max(args.minimum_limit, case['exploration']['maximumStateLimit']); mode = case.get('comparisonMode', 'exhaustive')
    common = ['--maximum-states', str(limit)]
    if args.comparison == 'exact':
        common += ['--comparison', 'exact']
    if args.prefix:
        limit = 1000000 if cid == 'tlc-test-mc-reachability' else 10000
        code, output, reason, duration = run([str(validator), 'native', 'report', '--case', cid, '--maximum-states', str(limit), '--comparison', 'exact'], case['timeoutSeconds'])
        match = re.search(r'Traversal counts · (\d+) initial identities · (\d+) distinct states · (\d+) retained transitions', output)
        verdicts = dict((line.split('  ')[0], 'undetermined') for line in output.splitlines() if '  UNDETERMINED ·' in line)
        if code == 0 and match and int(match[2]) == limit and 'INCOMPLETE ·' in output and verdicts:
            return {'status': 'ok', 'scope':'bounded exact', 'starts':int(match[1]), 'states':int(match[2]), 'edges':int(match[3]), 'verdicts':verdicts, 'duration':duration}
        return {'status':'failed','exit':code,'reason':reason,'duration':duration,'output':output[-10000:]}
    if mode == 'exhaustive':
        code, output, reason, duration = run([str(validator), 'native', 'check', '--case', cid, *common], case['timeoutSeconds'])
        match = re.search(r'native check ' + re.escape(cid) + r': (.*?); states=(\d+) edges=(\d+) (.*?); search exhausted;', output)
        if code == 0 and match:
            properties = dict(item.split('=', 1) for item in match[1].split()) if match[1] != 'no checks selected' else {}
            return {'status': 'ok', 'states': int(match[2]), 'edges': int(match[3]), 'verdicts': properties, 'scope': match[4], 'duration': duration}
    else:
        with tempfile.TemporaryDirectory(prefix='swifttla-parity-') as scratch:
            dest = pathlib.Path(scratch) / 'capture'
            code, output, reason, duration = run([str(validator), 'native', 'run', '--case', cid, '--output', str(dest), *common], case['timeoutSeconds'])
            reports = list(dest.rglob('report.json'))
            if code == 0 and len(reports) == 1:
                report = json.loads(reports[0].read_text())
                if mode == 'assumptions-only':
                    result = {key: report[key] for key in ('verdict', 'evaluatedValues')}
                else:
                    result = {key: report[key] for key in ('states', 'edges', 'properties', 'deadlock', 'graphComplete', 'search') if key in report}
                return {'status': 'ok', 'evidence': result, 'duration': duration}
    return {'status': 'failed', 'exit': code, 'reason': reason, 'duration': duration, 'output': output[-10000:]}

for case in sorted(manifest, key=lambda case: case['exploration']['maximumStateLimit']):
    cid = case['id']
    if cid in previous or (args.ids is not None and cid not in args.ids):
        continue
    row = {'id': cid, 'revision': revision, 'mode': case.get('comparisonMode', 'exhaustive'), **evaluate(case)}
    with args.output.open('a') as file:
        file.write(json.dumps(row, sort_keys=True) + '\n')
    print(json.dumps(row, sort_keys=True), flush=True)
