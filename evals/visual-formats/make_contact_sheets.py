#!/usr/bin/env python3
"""Stitch captured per-second frames into labeled contact sheet PNGs."""
import json
import sys
import textwrap
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont


def load_font(size: int):
    for p in [
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
    ]:
        try:
            return ImageFont.truetype(p, size)
        except Exception:
            pass
    return ImageFont.load_default()


def build_sheet(audit_path: Path) -> Path:
    audit = json.loads(audit_path.read_text(encoding="utf-8"))
    frames = audit["frames"]
    out_path = audit_path.parent / f"{audit['taskId']}-contact-sheet.png"

    cols = 3
    tile_w = 480
    img_h = 340
    header_h = 92
    pad = 16
    top_banner = 74
    rows = (len(frames) + cols - 1) // cols

    W = cols * tile_w + (cols + 1) * pad
    H = top_banner + rows * (img_h + header_h + pad) + pad

    canvas = Image.new("RGB", (W, H), (245, 246, 248))
    draw = ImageDraw.Draw(canvas)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_ts = load_font(15)
    f_cap = load_font(13)

    title = f"Task {audit['taskId']}: {audit['title']}"
    subtitle = (
        f"{audit['factsText']}  |  duration {audit['durationSeconds']:.1f}s  |  "
        f"issues: {len(audit['issues'])}  |  model: {audit['model']} ({audit['effort']})"
    )

    draw.rectangle([0, 0, W, top_banner - 6], fill=(24, 26, 32))
    draw.text((pad, 14), title, fill=(255, 255, 255), font=f_title)
    draw.text((pad, 44), subtitle, fill=(185, 192, 204), font=f_sub)

    for idx, fr in enumerate(frames):
        r, c = divmod(idx, cols)
        x = pad + c * (tile_w + pad)
        y = top_banner + r * (img_h + header_h + pad)

        draw.rounded_rectangle(
            [x, y, x + tile_w, y + header_h + img_h],
            radius=10,
            fill=(255, 255, 255),
            outline=(210, 214, 222),
            width=1,
        )
        is_wait = fr.get("waiting", False)
        hdr_bg = (255, 241, 232) if is_wait else (240, 243, 248)
        draw.rectangle([x + 1, y + 1, x + tile_w - 1, y + header_h], fill=hdr_bg)

        dom = fr["dom"]
        ts_label = f"t = {fr['t']:.1f}s  |  stmts: {fr['visibleStmts']}  |  svgNsDrops: {dom['htmlNamespaceSvgTags']}"
        if dom["strokedPathsWithoutFillNone"] > 0:
            ts_label += f"  |  noFillNone: {dom['strokedPathsWithoutFillNone']}"
        ts_color = (180, 50, 20) if (is_wait or dom["htmlNamespaceSvgTags"] > 0) else (24, 34, 52)
        draw.text((x + 10, y + 8), ts_label, fill=ts_color, font=f_ts)

        cap = fr.get("caption") or "(silent)"
        for li, line in enumerate(textwrap.wrap(cap, width=62)[:3]):
            draw.text((x + 10, y + 32 + li * 18), line, fill=(55, 62, 74), font=f_cap)

        im = Image.open(fr["imagePath"]).convert("RGB")
        im.thumbnail((tile_w - 12, img_h - 12), Image.Resampling.LANCZOS)
        ix = x + (tile_w - im.width) // 2
        iy = y + header_h + (img_h - im.height) // 2
        canvas.paste(im, (ix, iy))

    canvas.save(out_path)
    print(f"Saved {out_path}")
    return out_path


if __name__ == "__main__":
    run_dir = Path(sys.argv[1])
    for audit_file in sorted((run_dir / "contact_sheets").glob("*-audit.json")):
        build_sheet(audit_file)
