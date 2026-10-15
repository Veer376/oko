#!/usr/bin/env python3
"""Explicit opt-in Codex benchmark; fixture mode never contacts a service."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import tomllib


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--fixture', action='store_true', help='Exercise the report using the local protocol fixture.')
    modes.add_argument('--live', action='store_true', help='Authorize five preparations and forty short model turns using Companion authentication.')
    parser.add_argument('--output', type=Path, help='New output directory; defaults to a temporary directory.')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    if args.output:
        args.output.mkdir(parents=True, exist_ok=False)
        output = args.output.resolve()
    else:
        output = Path(tempfile.mkdtemp(prefix='companion-codex-benchmark-'))
    derived = output / 'Build'
    report = output / 'report.json'
    overrides = []
    if args.live:
        # No real action tools. Preserve the app's authentication home without
        # copying credentials or editing its config. Disable configured MCPs.
        config = Path.home() / 'Library/Application Support/MacVoiceCompanion/Codex/config.toml'
        if not config.is_file():
            parser.error("Sign in through Companion before running --live.")
        settings = tomllib.loads(config.read_text())
        for feature in ['shell_tool', 'code_mode', 'code_mode_host', 'computer_use', 'image_generation', 'apps', 'multi_agent', 'multi_agent_v2']:
            overrides += ['-c', f'features.{feature}=false']
        overrides += ['-c', 'web_search="disabled"']
        for name in settings.get('mcp_servers', {}):
            overrides += ['-c', f'mcp_servers.{json.dumps(name)}.enabled=false']
    runtime_arguments = overrides + ['app-server', '--listen', 'stdio://']
    options = ['-project', 'MacVoiceCompanion.xcodeproj', '-scheme', 'MacVoiceCompanion',
               '-configuration', 'Debug', '-destination', 'platform=macOS', '-derivedDataPath', str(derived),
               '-parallel-testing-enabled', 'NO']
    print(f'Benchmark mode: {"live" if args.live else "fixture"}; output: {output}', flush=True)
    with (output / 'build.log').open('w') as log:
        subprocess.run(['xcodebuild', 'build-for-testing', *options, 'CODE_SIGNING_ALLOWED=NO'], cwd=root,
                       stdout=log, stderr=subprocess.STDOUT, check=True)
    plans = list((derived / 'Build/Products').glob('MacVoiceCompanion*.xctestrun'))
    if len(plans) != 1:
        raise RuntimeError('Expected one test plan; inspect build.log.')
    with plans[0].open('rb') as handle:
        plan = plistlib.load(handle)
    for configuration in plan['TestConfigurations']:
        for target in configuration['TestTargets']:
            target.setdefault('EnvironmentVariables', {}).update({
                'COMPANION_CODEX_BENCHMARK': 'live' if args.live else 'fixture',
                'COMPANION_CODEX_BENCHMARK_OUTPUT': str(report),
                'COMPANION_CODEX_BENCHMARK_ARGUMENTS': json.dumps(runtime_arguments),
            })
    selected = plans[0].with_name('CompanionLatency.xctestrun')
    with selected.open('wb') as handle:
        plistlib.dump(plan, handle)
    with (output / 'test.log').open('w') as log:
        result = subprocess.run(['xcodebuild', 'test-without-building', '-xctestrun', str(selected),
                                 '-destination', 'platform=macOS,arch=arm64', '-parallel-testing-enabled', 'NO',
                                 '-only-testing:MacVoiceCompanionTests/CodexLatencyBenchmarkTests'],
                                cwd=root, stdout=log, stderr=subprocess.STDOUT)
    if report.exists():
        data = json.loads(report.read_text())
        print(json.dumps({'source': data['source'], 'coldSummary': data['coldSummary'], 'warmSummary': data['warmSummary'], 'report': str(report)}, indent=2))
    else:
        print(f'No report produced; inspect {output / "test.log"}')
    return result.returncode


if __name__ == '__main__':
    raise SystemExit(main())
