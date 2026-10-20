#!/usr/bin/env python3
"""Explicit development setup; never invoked by Companion.
Run: uv run --python 3.11 --with moonshine-voice==0.1.5 scripts/voice/setup-moonshine.py
"""
import argparse
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import shutil
import tempfile

REVISION = 'quantized_26_08_21'
FILES = ('adapter.ort', 'cross_kv.ort', 'decoder_kv.ort', 'encoder.ort',
         'frontend.weights.ort', 'frontend.model.ort', 'streaming_config.json', 'tokenizer.bin')
DEFAULT = Path.home() / 'Library/Application Support/Companion/Transcription/Moonshine/medium-streaming-en' / REVISION


def digest(path):
    with path.open('rb') as handle:
        return hashlib.file_digest(handle, 'sha256').hexdigest()


def verify(root):
    try:
        metadata = json.loads((root / 'installation.json').read_text())
        return (metadata['revision'] == REVISION and metadata['sdk'] == '0.1.5'
                and all((root / name).stat().st_size > 0
                        and digest(root / name) == metadata['sha256'][name] for name in FILES))
    except (OSError, KeyError, ValueError):
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--model', type=Path, default=DEFAULT)
    args = parser.parse_args()
    target = args.model.expanduser().resolve()
    if verify(target):
        print(f'Moonshine verified: {target}')
        return
    if target.exists():
        raise SystemExit(f'Existing model is incomplete or modified: {target}. Move it aside before retrying.')
    if importlib.metadata.version('moonshine-voice') != '0.1.5':
        raise SystemExit('Use the pinned moonshine-voice==0.1.5 setup environment.')
    from moonshine_voice import ModelArch
    from moonshine_voice.download import find_model_info, get_model_for_language
    arch = ModelArch(5)  # MEDIUM_STREAMING, shared with the pinned Swift SDK.
    info = find_model_info('en', arch)
    if not info['download_url'].rstrip('/').endswith('/medium-streaming-en/' + REVISION):
        raise SystemExit('Upstream model revision differs from the pinned app configuration.')
    target.parent.mkdir(parents=True, exist_ok=True)
    # The official downloader verifies catalog sizes/CRC32C and retains resumable
    # downloads. Only a complete verified directory is promoted into app discovery.
    source, actual_arch = get_model_for_language('en', arch, cache_root=target.parent / '.download-cache')
    if int(actual_arch) != 5:
        raise SystemExit('Unexpected model architecture; no substitution allowed.')
    with tempfile.TemporaryDirectory(prefix='.moonshine-install-', dir=target.parent) as stage:
        stage = Path(stage)
        for name in FILES:
            shutil.copyfile(Path(source) / name, stage / name)
        metadata = dict(sdk='0.1.5', revision=REVISION, language='en', architecture=5,
                        sha256={name: digest(stage / name) for name in FILES})
        (stage / 'installation.json').write_text(json.dumps(metadata, indent=2) + '\n')
        if not verify(stage):
            raise SystemExit('Model verification failed; installation was not published.')
        os.replace(stage, target)
    print(f'Moonshine ready: {target}')
    print('End-user download UI remains separate work. No running app was restarted.')


if __name__ == '__main__':
    main()
