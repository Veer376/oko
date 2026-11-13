"""Arrange only the harness's synthetic composer crops for visual inspection."""
import json
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

root = Path(__file__).resolve().parent
font = ImageFont.truetype('/System/Library/Fonts/Menlo.ttc', 18)
records = [json.loads((root / 'pending' / f'{attempt}.json').read_text()) for attempt in sys.argv[2:]]
if records and all(record['surface'] == 'gmail' for record in records if 'surface' in record) and all('surface' in r for r in records):
    # Gmail's long editor crop fits on one card. Keep undo on a second
    # sheet only when it exists instead of padding every failed case.
    def card(path, label, long):
        width, cap = 800, 460 if long else 104
        im = Image.open(path).convert('RGB') if path else Image.new('RGB', (1, 1), '#fff')
        im.thumbnail((width, 900))
        im = im.crop((0, 0, im.width, min(im.height, cap)))
        tile = Image.new('RGB', (width, im.height + 28), '#e5e7eb')
        ImageDraw.Draw(tile).text((5, 3), label, fill='black', font=font)
        tile.paste(im, (0, 28))
        return tile

    def grid(tiles, suffix, cols):
        width = 800
        heights = [max(im.height for im in tiles[i:i + cols]) for i in range(0, len(tiles), cols)]
        grid = Image.new('RGB', (width * cols, sum(heights)), '#d1d5db')
        y = 0
        for row, height in enumerate(heights):
            for col, im in enumerate(tiles[row * cols:(row + 1) * cols]):
                grid.paste(im, (col * width, y))
            y += height
        path = root / 'review-sheets' / f'{sys.argv[1]}-{suffix}.png'
        path.parent.mkdir(exist_ok=True)
        grid.save(path)
        print(path)

    def label(a):
        return f"{a['method']} {a['operation']} {a['textCase']} r{a['repetition']} {a['id'][9:17]}"

    for start in range(0, len(records), 6):
        page = records[start:start + 6]
        grid([card(a['V2'].get('path'), label(a), a['textCase'] == 'T2') for a in page], f'insert-{start // 6 + 1}', 3)
    restored = [a for a in records if a.get('undo', {}).get('restoreScreenshot')]
    for start in range(0, len(restored), 6):
        tiles = []
        for a in restored[start:start + 6]:
            tiles.append(card(a['undo']['restoreScreenshot'], label(a) + ' restore', False))
            tiles.append(card(a['undo'].get('undoScreenshot'), label(a) + ' Cmd-Z', a['textCase'] == 'T2'))
        grid(tiles, f'undo-{start // 6 + 1}', 2)
    sys.exit(0)

for start in range(0, len(records), 3):
    rows = []
    for record in records[start:start + 3]:
        paths = [record.get('V2', {}).get('path'), record.get('undo', {}).get('restoreScreenshot'),
                 record.get('undo', {}).get('undoScreenshot')]
        tiles = []
        for column, path in enumerate(paths):
            image = Image.open(path).convert('RGB') if path else Image.new('RGB', (1172, 130), 'white')
            # Full originals remain available; this sheet omits empty whitespace.
            height = min(image.height, 600 if column != 1 and record['textCase'] == 'T2' else 130)
            image = image.crop((0, 0, image.width, height))
            width = 1172
            image.thumbnail((width, height))
            tile = Image.new('RGB', (width, height + 52), '#e5e7eb')
            draw = ImageDraw.Draw(tile)
            label = ['INSERT', 'RESTORE', 'ONE CMD-Z'][column]
            draw.text((8, 4), f"{record['method']} {record['operation']} {record['textCase']} r{record['repetition']} {label}", fill='black', font=font)
            draw.text((8, 27), record['id'], fill='black', font=font)
            tile.paste(image, (0, 52))
            tiles.append(tile)
        row = Image.new('RGB', (3516, max(t.height for t in tiles)), '#d1d5db')
        for column, tile in enumerate(tiles): row.paste(tile, (column * 1172, 0))
        rows.append(row)
    sheet = Image.new('RGB', (3516, sum(r.height for r in rows)), '#d1d5db')
    y = 0
    for row in rows: sheet.paste(row, (0, y)); y += row.height
    directory = root / 'review-sheets'
    directory.mkdir(exist_ok=True)
    target = directory / f'{sys.argv[1]}-{start // 3 + 1}.png'
    sheet.save(target)
    print(target)
