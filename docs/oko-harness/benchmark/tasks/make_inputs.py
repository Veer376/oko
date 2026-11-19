#!/usr/bin/env python3
"""Regenerate the benchmark's made-up inputs: the test folder and the window screenshots.

Both outputs are committed, so a benchmark run never needs this script. Rerun it only after
editing a screen's HTML or the files below, then check the task pass checks still hold.

  python3 make_inputs.py            # files and screens
  python3 make_inputs.py --files    # the test folder only
  python3 make_inputs.py --screens  # the screenshots only (needs Google Chrome)
"""
import argparse
import json
import random
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")


def pdf(text):
    """A minimal valid one-page PDF showing one line of text."""
    stream = f"BT /F1 18 Tf 72 720 Td ({text}) Tj ET".encode()
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>",
               b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
               b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
               b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"\nendstream",
               b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    out, offsets = bytearray(b"%PDF-1.4\n"), []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += b"%d 0 obj\n" % number + body + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    out += b"".join(b"%010d 00000 n \n" % offset for offset in offsets)
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)
    return bytes(out)


def png(width, height, rgb):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    row = b"\x00" + bytes(rgb) * width
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(row * height, 9)) + chunk(b"IEND", b""))


def sales_csv():
    rng = random.Random(2026)  # Fixed seed: the file and its size never change.
    rows = ["date,region,product,units,revenue"]
    regions, products = ["North", "South", "East", "West"], ["Notebook", "Backpack", "Bottle", "Lamp", "Headphones"]
    day = 0
    while sum(len(r) + 1 for r in rows) < 50_000:
        units = rng.randint(1, 40)
        rows.append(f"2026-{1 + day // 28 % 12:02d}-{1 + day % 28:02d},{rng.choice(regions)},{rng.choice(products)},{units},{units * rng.randint(9, 60)}")
        day += 1
    return "\n".join(rows) + "\n"


FILES = {
    "invoice-1040.pdf": pdf("Invoice INV-1040 - Harbor Studio - 12,400 - Paid"),
    "invoice-1041.pdf": pdf("Invoice INV-1041 - Lumen Labs - 8,750 - Unpaid"),
    "invoice-1042.pdf": pdf("Invoice INV-1042 - Northgate Foods - 15,200 - Unpaid"),
    "lease-agreement.pdf": pdf("Lease agreement - Flat 4B - 12 months"),
    "travel-insurance.pdf": pdf("Travel insurance - policy TI-55120"),
    "product-brochure.pdf": pdf("Product brochure - autumn range"),
    "tax-summary-2025.pdf": pdf("Tax summary 2025"),
    "backup.sh": "#!/bin/sh\n# Copies the weekly report into the archive folder.\nSOURCE=\"weekly-report.txt\"\nDESTINATION=\"archive\"\n\n"
                 "mkdir -p \"$DESTINATION\"\ncp \"$SOURCE\" \"$DESTINATON/\"\necho \"Backed up $SOURCE\"\n",
    "weekly-report.txt": "Weekly report, 10-14 November 2026\n\nShipped the onboarding fixes. Support tickets fell from 41 to 29.\n",
    "meeting-notes.txt": "Team meeting, 17 November 2026\n\n- The spring offsite moves to Lisbon, 16-18 March 2027.\n"
                         "- Budget approved: 4,200 euros.\n- Dev books the venue by 1 December.\n",
    "sales-2026.csv": sales_csv(),
    "todo.md": "# To do\n\n- Renew passport\n- Book dentist follow-up\n- Send Q4 numbers to Priya\n",
    "readme.txt": "Files for the Oko benchmark. Everything here is made up.\n",
    "logo.svg": '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><circle cx="32" cy="32" r="28" fill="#0a84ff"/></svg>\n',
    "budget.csv": "category,monthly\nrent,18000\ngroceries,6000\ntransport,2500\n",
    "contacts.vcf": "BEGIN:VCARD\nVERSION:3.0\nFN:Priya Raman\nEMAIL:priya.raman@example.com\nEND:VCARD\n",
    "photo-placeholder.png": png(64, 64, (120, 160, 200)),
    "notes-archive.txt": "Old notes, kept for reference.\n- Wi-Fi router moved to the hallway.\n- Bike service due in spring.\n",
    "config.json": '{\n  "theme": "light",\n  "autosave": true\n}\n',
    "presentation-outline.md": "# Q4 review outline\n\n1. Results\n2. Costs\n3. Next quarter\n",
}


def write_files():
    folder = HERE / "files"
    folder.mkdir(exist_ok=True)
    for stale in folder.iterdir():
        if stale.name not in FILES:
            stale.unlink()
    for name, content in FILES.items():
        (folder / name).write_bytes(content if isinstance(content, bytes) else content.encode())
    sizes = {name: (folder / name).stat().st_size for name in FILES}
    biggest = max(sizes, key=sizes.get)
    assert biggest == "sales-2026.csv" and sorted(sizes.values())[-2] * 5 < sizes[biggest], sizes
    assert sum(name.endswith(".pdf") for name in FILES) == 7 and len(FILES) == 20
    print(f"files: {len(FILES)} written; biggest {biggest} at {sizes[biggest]} bytes")


def render_screens():
    if not CHROME.exists():
        raise SystemExit("Google Chrome is needed to render the screens.")
    screens = json.loads((HERE / "screens" / "screens.json").read_text())
    with tempfile.TemporaryDirectory(prefix="oko-benchmark-chrome-") as profile:
        for name, screen in screens.items():
            source, target = HERE / "screens" / f"{name}.html", HERE / "screens" / f"{name}.png"
            # A throwaway profile keeps the person's own Chrome profile untouched.
            subprocess.run([str(CHROME), "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run",
                            "--no-default-browser-check", "--disable-extensions", f"--user-data-dir={profile}",
                            "--force-device-scale-factor=2", f"--window-size={screen['width']},{screen['height']}",
                            f"--screenshot={target}", source.as_uri()],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
            width, height = struct.unpack(">II", target.read_bytes()[16:24])
            assert (width, height) == (screen["width"] * 2, screen["height"] * 2), (name, width, height)
            print(f"screen: {name}.png {width}x{height}, {target.stat().st_size // 1024} KB")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--files", action="store_true")
    parser.add_argument("--screens", action="store_true")
    args = parser.parse_args()
    if args.files or not args.screens:
        write_files()
    if args.screens or not args.files:
        render_screens()
