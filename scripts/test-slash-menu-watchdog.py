#!/usr/bin/env python3
"""Bound a slash fixture run; sample only its isolated XCTest host on timeout."""
import argparse
import os
import pathlib
import signal
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--timeout', type=int, default=180)
parser.add_argument('--artifact-directory', required=True)
parser.add_argument('--host-path', required=True, help='Exact isolated MacVoiceCompanion.app executable path')
parser.add_argument('command', nargs=argparse.REMAINDER)
args = parser.parse_args()
command = args.command[1:] if args.command[:1] == ['--'] else args.command
if not command:
    parser.error('A fixture test command is required')
artifacts = pathlib.Path(args.artifact_directory)
artifacts.mkdir(parents=True, exist_ok=True)
with (artifacts / 'test.log').open('wb') as output:
    child = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        sys.exit(child.wait(timeout=args.timeout))
    except subprocess.TimeoutExpired:
        # Never sample or stop the user's installed app. Match exact test products.
        processes = subprocess.check_output(['ps', '-axo', 'pid=,command='], text=True)
        host_pids = []
        expected_host = os.path.realpath(args.host_path)
        for line in processes.splitlines():
            fields = line.strip().split(None, 1)
            # Xcode can canonicalize /tmp to /private/tmp (or the reverse).
            executable = fields[1].split(' ', 1)[0] if len(fields) == 2 else ''
            if executable and os.path.realpath(executable) == expected_host:
                host_pids.append(int(fields[0]))
        for pid in host_pids:
            try:
                subprocess.run(['/usr/bin/sample', str(pid), '1', '-file', str(artifacts / f'host-{pid}.sample.txt')],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10, check=False)
            except subprocess.TimeoutExpired:
                pass
        os.killpg(child.pid, signal.SIGTERM)
        for pid in host_pids:
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        try:
            child.wait(timeout=10)
        except subprocess.TimeoutExpired:
            os.killpg(child.pid, signal.SIGKILL)
        print(f'Slash fixture exceeded {args.timeout}s; isolated host samples: {len(host_pids)}', file=sys.stderr)
        sys.exit(124)
