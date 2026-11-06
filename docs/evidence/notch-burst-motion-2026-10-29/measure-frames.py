"""Measure retained native compositor PNG contours. Requires Pillow.

Usage: python3 measure-frames.py EXTRACTED_RAW_FRAME_DIRECTORY
The directory contains pixel-geometry.json and compositor/*.png.
Top-row dark extents include the entire shell, ignoring white/gray glyph
holes inside it. This avoids mistaking text pixels for a contour edge.
"""
from pathlib import Path
import json
import sys
from PIL import Image

root = Path(sys.argv[1])
rows = json.loads((root / 'pixel-geometry.json').read_text())
for row in rows:
    image = Image.open(root / 'compositor' / row['file']).convert('RGB')
    # Captures use 2x backing scale; sample y=10 points below the top edge.
    dark = [x for x in range(image.width) if max(image.getpixel((x, 20))) < 200]
    if not dark:
        raise ValueError('No shell contour: ' + row['file'])
    row['left'] = dark[0] / 2
    row['right'] = (dark[-1] + 1) / 2
    row['width'] = row['right'] - row['left']
(root / 'pixel-geometry.json').write_text(json.dumps(rows, indent=2) + '\n')
