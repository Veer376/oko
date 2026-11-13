#!/usr/bin/env python3
"""Render the public website and copy its design assets to a static folder."""

import argparse
from html import escape
import os
from pathlib import Path
import re
from shutil import copyfile

ROOT = Path(__file__).resolve().parents[1]
BRAND = ROOT / "Configuration/Brand.xcconfig"
PAGES = ("index.html", "privacy/index.html", "terms/index.html", "licenses/index.html")
ASSETS = (
    "signature.css",
    "brand/mark.js", "brand/shapes.js", "brand/favicon.svg", "brand/eyes-small.svg",
    "eyes/engine.js", "icons/icons.js",
)


def build(output: Path) -> None:
    setting = re.search(r"^APP_DISPLAY_NAME\s*=\s*(.+)$", BRAND.read_text(), re.MULTILINE)
    if not setting or not (name := os.environ.get("APP_DISPLAY_NAME", setting[1]).strip()):
        raise SystemExit("Set a nonempty APP_DISPLAY_NAME in Configuration/Brand.xcconfig.")
    # Render once so metadata, visible copy, accessibility labels and the
    # no-script page all agree. Demo code reads the rendered data attribute.
    app_name = escape(name, quote=True)
    for page in PAGES:
        target = output / page
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text((ROOT / "Website" / page).read_text().replace("{{app_name}}", app_name))
    for asset in ASSETS:
        target = output / "assets" / asset
        target.parent.mkdir(parents=True, exist_ok=True)
        copyfile(ROOT / "Design" / asset, target)
    for filename in ("site.js", "site.css"):
        target = output / "site" / filename
        target.parent.mkdir(parents=True, exist_ok=True)
        copyfile(ROOT / "Website/site" / filename, target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/website")
    args = parser.parse_args()
    output = args.output.resolve()
    if any(output.is_relative_to(ROOT / source) for source in ("Website", "Design")) or output == ROOT:
        parser.error("Choose an output directory outside the source folders.")
    build(output)
    print(f"Public site built at {output}")
