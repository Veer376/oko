#!/usr/bin/env python3
"""
Builds Oko's drag-to-Applications disk image.

The artwork comes from `scripts/render-dmg-artwork.swift` (CoreGraphics, no third-party
dependencies) and lives in `Design/installer/`. Finder draws the window from the image's
`.DS_Store`, which this script writes by laying the window out in Finder over AppleScript.

  render-dmg-artwork.swift ─► dmg-background.png (600×520) ┐
                              dmg-background@2x.png (1200×1040) ┴─ tiffutil ─► .background/background.tiff
  staging/  Oko.app, Applications → /Applications, .background/
     └─ hdiutil create (UDRW, HFS+) ─► attach ─► Finder lays out the window
        ─► add .VolumeIcon.icns ─► hide dot items ─► detach
        └─ hdiutil convert (UDZO) ─► dist/Oko.dmg

Finder adds its own chrome height to a position it is given (31 pt on a window with a tab
bar), so each icon is set, read back and corrected until Finder stores the intended point.

Usage:
  # Render the artwork and check it:
  python3 scripts/build-dmg.py --preview-only --self-test

  # Build the disk image from a built, signed Oko.app, and keep a picture of the real window:
  python3 scripts/build-dmg.py --app /Applications/Oko.app --output dist/Oko.dmg \
      --snapshot Design/installer/dmg-finder.png
"""

from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Window content in points, matching scripts/render-dmg-artwork.swift. The artwork is taller
# than the window, so a Finder that shows no tab bar (and so more content) still sees black.
WINDOW_W = 600
WINDOW_H = 380
# Finder's `bounds` include its chrome: the title bar and, on macOS 26, the tab bar.
CHROME_H = 68
APP_ICON_POS = (160, 182)
APPS_ICON_POS = (440, 182)
ICON_SIZE = 104
TEXT_SIZE = 13
# Where dot items go if the person shows hidden files: outside the window.
HIDDEN_ITEM_POS = (WINDOW_W + 300, 100)


def render_assets(assets_dir: Path, self_test: bool) -> tuple[Path, Path]:
    script = Path(__file__).resolve().parent / "render-dmg-artwork.swift"
    cmd = ["swift", str(script), str(assets_dir)]
    if self_test:
        cmd.append("--self-test")
    subprocess.run(cmd, check=True)
    return assets_dir / "dmg-background.png", assets_dir / "dmg-background@2x.png"


def make_background(bg_1x: Path, bg_2x: Path, out: Path) -> None:
    """One TIFF holding both sizes, so Finder draws 660×440 points at any screen scale.

    A lone 1320×880 PNG is drawn at 1320×880 points: twice the window, cropped.
    """
    subprocess.run(["tiffutil", "-cathidpicheck", str(bg_1x), str(bg_2x), "-out", str(out)], check=True)


def attach(image: Path) -> tuple[str, Path]:
    out = subprocess.run(
        ["hdiutil", "attach", "-readwrite", "-noverify", "-noautoopen", "-plist", str(image)],
        check=True, capture_output=True,
    ).stdout
    for entity in plistlib.loads(out)["system-entities"]:
        if "mount-point" in entity:
            return entity["dev-entry"], Path(entity["mount-point"])
    raise RuntimeError("hdiutil attach reported no mount point")


def detach(device: str) -> None:
    for extra in ([], ["-force"]):
        if subprocess.run(["hdiutil", "detach", device, *extra], check=False).returncode == 0:
            return
    raise RuntimeError(f"Could not detach {device}")


def layout_window(volume_name: str) -> None:
    left, top = 200, 140
    right, bottom = left + WINDOW_W, top + WINDOW_H + CHROME_H
    hidden_x, hidden_y = HIDDEN_ITEM_POS
    script = f'''
    tell application "Finder"
        tell disk "{volume_name}"
            open
            delay 1
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set the bounds of container window to {{{left}, {top}, {right}, {bottom}}}
            set viewOptions to the icon view options of container window
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to {ICON_SIZE}
            set text size of viewOptions to {TEXT_SIZE}
            set label position of viewOptions to bottom
            set shows item info of viewOptions to false
            set shows icon preview of viewOptions to false
            set background picture of viewOptions to file ".background:background.tiff"
            my place(item "Oko.app" of container window, {{{APP_ICON_POS[0]}, {APP_ICON_POS[1]}}})
            my place(item "Applications" of container window, {{{APPS_ICON_POS[0]}, {APPS_ICON_POS[1]}}})
            try
                set position of item ".background" of container window to {{{hidden_x}, {hidden_y}}}
            end try
            close
            open
            update without registering applications
            delay 1
            my place(item "Oko.app" of container window, {{{APP_ICON_POS[0]}, {APP_ICON_POS[1]}}})
            my place(item "Applications" of container window, {{{APPS_ICON_POS[0]}, {APPS_ICON_POS[1]}}})
            close
        end tell
    end tell

    -- Set, read back, and correct by what Finder added, until it stores the target.
    on place(theItem, goal)
        tell application "Finder"
            set asked to goal
            repeat 4 times
                set position of theItem to asked
                set stored to position of theItem
                if stored = goal then exit repeat
                set asked to {{(item 1 of asked) + (item 1 of goal) - (item 1 of stored), (item 2 of asked) + (item 2 of goal) - (item 2 of stored)}}
            end repeat
            if position of theItem is not goal then error "Finder kept " & (position of theItem as text) & " for " & (goal as text)
        end tell
    end place
    '''
    subprocess.run(["osascript", "-e", script], check=True)


def snapshot(volume_name: str, out: Path) -> None:
    """A picture of the real Finder window, the only honest preview of the installer."""
    window_id = subprocess.run(
        ["osascript", "-e", f'tell application "Finder" to open disk "{volume_name}"',
         "-e", "delay 1.5", "-e", 'tell application "Finder" to get id of front window'],
        check=True, capture_output=True, text=True,
    ).stdout.strip()
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["screencapture", "-x", "-o", f"-l{window_id}", str(out)], check=True)
    subprocess.run(["osascript", "-e", f'tell application "Finder" to close (windows whose name is "{volume_name}")'], check=False, capture_output=True)
    print(f"SNAPSHOT: {out}")


def build_dmg(app_path: Path, output_dmg: Path, background: Path, volume_name: str, snapshot_path: Path | None) -> None:
    if not app_path.exists():
        raise FileNotFoundError(f"App bundle not found: {app_path}")
    # Finder addresses the disk by name, and the background is stored against that name,
    # so the image is laid out under its final name. Never eject someone's disk for it.
    if Path("/Volumes", volume_name).exists():
        sys.exit(f"Eject the mounted “{volume_name}” disk first, then run this again.")
    output_dmg.parent.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="oko-dmg-") as tmp:
        tmp_dir = Path(tmp)
        staging = tmp_dir / "staging"
        bg_dir = staging / ".background"
        bg_dir.mkdir(parents=True)
        shutil.copy2(background, bg_dir / "background.tiff")
        shutil.copytree(app_path, staging / "Oko.app", symlinks=True)
        os.symlink("/Applications", staging / "Applications")

        rw_dmg = tmp_dir / "Oko-rw.dmg"
        subprocess.run(
            ["hdiutil", "create", "-volname", volume_name, "-srcfolder", str(staging),
             "-fs", "HFS+", "-format", "UDRW", "-ov", str(rw_dmg)],
            check=True,
        )
        device, mount_point = attach(rw_dmg)
        try:
            layout_window(volume_name)
            # The disk shows Oko's icon in the title bar and on the desktop. It goes in after
            # Finder's layout, whose `update` deletes a .VolumeIcon.icns it finds.
            icon = app_path / "Contents/Resources/AppIcon.icns"
            if icon.exists():
                shutil.copy2(icon, mount_point / ".VolumeIcon.icns")
                subprocess.run(["xcrun", "SetFile", "-a", "C", str(mount_point)], check=True)
            # Dot items stay hidden even where Finder shows hidden files by flag.
            dot_items = [p for p in (mount_point / ".background", mount_point / ".VolumeIcon.icns") if p.exists()]
            subprocess.run(["chflags", "hidden", *map(str, dot_items)], check=True)
            # fseventsd writes this on the read-write mount; the shipped image needs none.
            shutil.rmtree(mount_point / ".fseventsd", ignore_errors=True)
            subprocess.run(["sync"], check=True)
        finally:
            detach(device)

        if output_dmg.exists():
            output_dmg.unlink()
        subprocess.run(
            ["hdiutil", "convert", str(rw_dmg), "-format", "UDZO", "-imagekey", "zlib-level=9", "-o", str(output_dmg)],
            check=True,
        )
    print(f"BUILT_DMG: {output_dmg}")
    if snapshot_path:
        # The shipped image, opened read-only as a person would.
        subprocess.run(["hdiutil", "attach", "-readonly", "-noautoopen", str(output_dmg)], check=True, capture_output=True)
        try:
            snapshot(volume_name, snapshot_path)
        finally:
            subprocess.run(["hdiutil", "detach", str(Path("/Volumes", volume_name))], check=False, capture_output=True)


def main() -> int:
    parser = argparse.ArgumentParser(description="Build Oko's drag-to-Applications disk image.")
    parser.add_argument("--app", type=Path, help="Path to a built Oko.app bundle")
    parser.add_argument("--output", type=Path, default=Path("dist/Oko.dmg"), help="Output DMG path")
    parser.add_argument("--assets-dir", type=Path, default=Path("Design/installer"), help="Directory for the rendered artwork")
    parser.add_argument("--volume-name", default="Oko", help="Mounted DMG volume name")
    parser.add_argument("--preview-only", action="store_true", help="Only render the artwork")
    parser.add_argument("--snapshot", type=Path, help="Save a picture of the real Finder window here")
    parser.add_argument("--self-test", action="store_true", help="Check the artwork: light only where the way is drawn")
    args = parser.parse_args()

    bg_1x, bg_2x = render_assets(args.assets_dir, self_test=args.self_test)

    if not args.preview_only:
        if not args.app:
            parser.error("--app is required unless --preview-only is set")
        with tempfile.TemporaryDirectory(prefix="oko-dmg-bg-") as tmp:
            background = Path(tmp) / "background.tiff"
            make_background(bg_1x, bg_2x, background)
            build_dmg(args.app, args.output, background, args.volume_name, args.snapshot)

    return 0


if __name__ == "__main__":
    sys.exit(main())
