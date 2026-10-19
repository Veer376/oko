#!/usr/bin/env python3
"""Retain exact reference receipts and identify fixture images independently of AX."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
from PIL import Image


def export_reference(rollout, call_id, expected_code, destination):
    records = []
    with Path(rollout).open() as source:
        for line in source:
            row = json.loads(line)
            if row.get('type') == 'response_item' and row.get('payload', {}).get('call_id') == call_id:
                records.append(row)
    calls = [r for r in records if r['payload']['type'] == 'function_call']
    outputs = [r for r in records if r['payload']['type'] == 'function_call_output']
    if len(calls) != 1 or len(outputs) != 1:
        raise ValueError('Need exactly one original call and output; no transcription accepted')
    call = calls[0]['payload']
    if call.get('namespace') != 'mcp__cua_repl' or call.get('name') != 'js':
        raise ValueError('Receipt is not the reference CUA JS tool')
    if json.loads(call['arguments'])['code'].strip() != expected_code.strip():
        raise ValueError('Original operation differs from frozen comparison code')
    raw = ''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in [calls[0], outputs[0]])
    Path(destination, 'original-tool-records.jsonl').write_text(raw)
    content = []
    for block in outputs[0]['payload']['output']:
        if block['type'] == 'input_text':
            content.append({'type': 'text', 'text': block['text']})
        elif block['type'] == 'input_image':
            url = block.get('image_url', '')
            if not isinstance(url, str) or not url.startswith('data:image/') or ';base64,' not in url:
                raise ValueError('Original image bytes unavailable; no inferred image accepted')
            prefix, data = url.split(';base64,', 1)
            content.append({'type': 'image', 'mimeType': prefix[5:], 'data': data})
        else:
            raise ValueError('Unrecognized original output block')
    return {'content': content, 'provenance': {'kind': 'automatic_current_chat_transcript_export',
            'call_id': call_id, 'source': str(rollout),
            'records_sha256': hashlib.sha256(raw.encode()).hexdigest()}}


def image_identity(path, oracle):
    with Image.open(path) as image:
        image.load()
        if image.width * image.height > 20_000_000:
            raise ValueError('Image exceeds fixture capture bound')
        rgb = image.convert('RGB')
        w = oracle['windows'][0]
        sx, sy = image.width / w['frame']['width'], image.height / w['frame']['height']
        marker = w['visualMarker']['frame']
        bits = []
        colors = []
        for i in range(8):
            x = round((marker['x'] + (i + .5) * marker['width'] / 8) * sx)
            y = round(image.height - (marker['y'] + marker['height'] / 2) * sy)
            if x < 2 or y < 2 or x + 2 >= image.width or y + 2 >= image.height:
                raise ValueError('Marker outside image; coordinate mapping unresolved')
            pixels = [rgb.getpixel((px, py)) for px in range(x-1, x+2) for py in range(y-1, y+2)]
            color = [sum(p[c] for p in pixels) / len(pixels) for c in range(3)]
            colors.append(color)
            red, _, blue = color
            bits.append(1 if red > 150 and red > blue + 80 else 0 if blue > 150 and blue > red + 80 else None)
        labels = ['A', 'B']
        selected = next((labels[i] for i, window in enumerate(oracle['windows'])
                         if bits == window['visualMarker']['bits']), None)
        return {'decoded': True, 'format': image.format.lower(), 'width': image.width,
                'height': image.height, 'bits': bits, 'colors': colors, 'window': selected}


def retain(receipt, oracle, destination):
    destination = Path(destination)
    texts = [b['text'] for b in receipt.get('content', []) if b['type'] == 'text']
    samples = [json.loads(line[len('CUA_OBSERVATION '):]) for text in texts for line in text.splitlines()
               if line.startswith('CUA_OBSERVATION ')]
    images = [b for b in receipt.get('content', []) if b['type'] == 'image']
    if receipt.get('isError') or len(samples) != 1 or len(images) != 1:
        raise ValueError('Need one complete sample and one original image')
    sample, image = samples[0], images[0]
    if type(sample.get('index')) is not int or not isinstance(sample.get('state'), str):
        raise ValueError('Sample schema unavailable')
    raw = base64.b64decode(image['data'], validate=True)
    if not raw or len(raw) > 20 * 1024 * 1024:
        raise ValueError('Image unavailable or exceeds capture bound')
    path = destination / 'screenshot.bin'
    path.write_bytes(raw)
    identity = image_identity(path, oracle)
    renamed = destination / ('screenshot.' + ('jpg' if identity['format'] == 'jpeg' else identity['format']))
    path.rename(renamed)
    (destination / 'ax.txt').write_text(sample.pop('state'))
    state = (destination / 'ax.txt').read_text()
    ax_labels = [label for label in ['A', 'B'] if f'Companion Native Fixture — {label}' in state]
    sample.update(image=identity, axWindow=ax_labels[0] if len(ax_labels) == 1 else None,
                  axMatchesImage=len(ax_labels) == 1 and ax_labels[0] == identity['window'],
                  image_sha256=hashlib.sha256(raw).hexdigest())
    (destination / 'sample.json').write_text(json.dumps(sample, indent=2) + '\n')
    for file in ['ax.txt', renamed.name, 'sample.json']:
        (destination / file).chmod(0o400)
    return sample


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', required=True)
    parser.add_argument('--receipt')
    parser.add_argument('--rollout')
    parser.add_argument('--call-id')
    args = parser.parse_args()
    directory = Path(args.directory)
    if args.rollout:
        receipt = export_reference(args.rollout, args.call_id,
                                   (directory.parent.parent / 'operation.js').read_text(), directory)
        (directory / 'tool-receipt.json').write_text(json.dumps(receipt) + '\n')
    else:
        receipt = json.loads(Path(args.receipt).read_text())
    print(json.dumps(retain(receipt, json.loads((directory/'before.json').read_text()), directory)))
