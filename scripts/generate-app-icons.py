#!/usr/bin/env python3
"""Render the checked-in macOS icon catalog from the signature eye artwork."""

import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "Configuration/Assets.xcassets"
INFO = {"author": "xcode", "version": 1}


def write_manifest(path: Path, **contents) -> None:
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps({"info": INFO, **contents}, indent=2) + "\n")


def render(svg: str, output: Path, format: str) -> None:
    subprocess.run(["rsvg-convert", "--format", format, "--output", str(output)],
                   input=svg.encode(), check=True)


def main() -> None:
    eyes = json.loads((ROOT / "Design/kit/marks.json").read_text())["agent"]
    ink = json.loads((ROOT / "Design/tokens.json").read_text())["signature"]["colors"]["ink"]

    def paths(drawing: str) -> str:
        return "".join(f'<path d="{path}"/>' for path in eyes[drawing])

    write_manifest(CATALOG)
    app = CATALOG / "AppIcon.appiconset"
    sizes = (16, 32, 128, 256, 512)
    write_manifest(app, images=[
        {"idiom": "mac", "size": f"{size}x{size}", "scale": f"{scale}x", "filename": f"Eyes-{size * scale}.png"}
        for size in sizes for scale in (1, 2)
    ])
    for px in sorted({size * scale for size in sizes for scale in (1, 2)}):
        drawing, scale = ("micro", 3.55) if px <= 32 else ("display", 3.15)
        svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{px}" height="{px}" viewBox="0 0 1024 1024">
        <defs>
          <linearGradient id="body" x2="0" y2="1"><stop stop-color="#1e1e1c"/><stop offset="1" stop-color="#030303"/></linearGradient>
          <linearGradient id="edge" x2="0" y2="1"><stop stop-color="#fff" stop-opacity=".26"/><stop offset="1" stop-color="#fff" stop-opacity=".05"/></linearGradient>
        </defs>
        <rect x="100" y="100" width="824" height="824" rx="186" fill="url(#body)"/>
        <rect x="104" y="104" width="816" height="816" rx="182" fill="none" stroke="url(#edge)" stroke-width="8"/>
        <g fill="#{ink}" transform="translate(512 512) scale({scale})">{paths(drawing)}</g>
        </svg>'''
        render(svg, app / f"Eyes-{px}.png", "png")

    menu = CATALOG / "MenuBarEyes.imageset"
    write_manifest(menu, images=[{"idiom": "universal", "filename": "Eyes.pdf"}],
                   properties={"preserves-vector-representation": True, "template-rendering-intent": "template"})
    render(f'<svg xmlns="http://www.w3.org/2000/svg" width="20pt" height="13pt" viewBox="-112 -72 224 144">{paths("micro")}</svg>',
           menu / "Eyes.pdf", "pdf")


if __name__ == "__main__":
    main()
