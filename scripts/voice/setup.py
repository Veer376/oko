#!/usr/bin/env python3
"""Explicit development setup. Never called by the app or an inference worker."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('provider', choices=['kokoro', 'nano', 'all'])
    parser.add_argument('--root', type=Path, default=Path.home() / 'Library/Application Support/Companion/Speech')
    args = parser.parse_args()
    uv = shutil.which('uv')
    if not uv:
        raise SystemExit('Install uv before running explicit voice setup.')
    providers = ['kokoro', 'nano'] if args.provider == 'all' else [args.provider]
    for provider in providers:
        target = args.root.resolve() / provider
        target.mkdir(parents=True, exist_ok=True)
        python = target / 'python/bin/python'
        if not python.exists():
            subprocess.run([uv, 'venv', '--python', '3.11.15', str(target / 'python')], check=True)
        requirements = Path(__file__).parent / (provider + '-requirements.txt')
        subprocess.run([uv, 'pip', 'sync', '--python', str(python), str(requirements)], check=True)
        if provider == 'kokoro':
            repository = 'mlx-community/Kokoro-82M-bf16'
            revision = 'a71e4d38b236d968966a2002c4c895dbd12b1c3c'
            patterns = ['config.json', 'kokoro-v1_0.safetensors'] + [
                f'voices/{voice}.safetensors' for voice in ['af_heart', 'af_bella', 'am_adam', 'bf_emma', 'bm_george']]
        else:
            repository = 'ResembleAI/chatterbox-nano'
            revision = '71ccd1d0081b430592cea481f4307e764e07bc64'
            patterns = ['t3_nano_v1.safetensors', 's3gen_meanflow.safetensors', 've.safetensors',
                        'conds.pt', 'vocab.json', 'merges.txt', 'added_tokens.json',
                        'special_tokens_map.json', 'tokenizer_config.json']
        # Pass metadata through argv, never through shell interpolation.
        code = '''import json,sys
from huggingface_hub import snapshot_download
data=json.loads(sys.argv[1])
snapshot_download(data['repository'], revision=data['revision'], allow_patterns=data['patterns'], local_dir=data['model'])
'''
        metadata = dict(repository=repository, revision=revision, patterns=patterns,
                        model=str(target / 'model'))
        subprocess.run([str(python), '-c', code, json.dumps(metadata)], check=True)
        (target / 'installation.json').write_text(json.dumps(metadata, indent=2))
        print(f'{provider}: ready at {target}', flush=True)


if __name__ == '__main__':
    main()
