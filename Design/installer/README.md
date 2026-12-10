# Installer

The disk image window: Oko's icon, the way to the Applications folder, and the folder, on pure black.

![The real Finder window](dmg-finder.png)

| File | What it is |
| --- | --- |
| `dmg-background.png`, `dmg-background@2x.png` | The window's artwork at 600 × 520 points, rendered by [`scripts/render-dmg-artwork.swift`](../../scripts/render-dmg-artwork.swift). The build joins them into one TIFF so Finder draws the right size on any screen. |
| `dmg-finder.png` | A screenshot of the real Finder window, taken from the built image. Mock-ups are not proof: Finder decides the chrome, the labels and where icons land. |

## The picture

- **Ground.** Pure black, the notch's body. Finder writes icon names black in Light and white in Dark, so on pure black the names vanish in Light (the picture says it) and read as ink in Dark.
- **The way.** A dotted curve leaves the Oko icon and grows and brightens through the pen's Glacier palette into the pen's hand loop around the folder: the ring Oko draws on screen (`StagePenRenderer.handLoop`). The loop stays above the folder's name.
- **Nothing else.** No headline, no footer, no boxes. The window title and the disk's icon carry the name.

## Build

```sh
python3 scripts/build-dmg.py --app /Applications/Oko.app --output dist/Oko.dmg \
    --self-test --snapshot Design/installer/dmg-finder.png
```

- Eject any mounted disk named Oko first; the build stops rather than eject it.
- Finder lays the window out over AppleScript, so the build needs a logged-in session and permission for the terminal to control Finder.
- Finder adds its chrome height to icon positions it is given; the build reads each one back and corrects it.
- `--self-test` fails if anything lights the ground outside the curve and the loop, or if the way reaches a name.

Not yet checked: the window under Dark appearance (white names), and a Mac without the macOS 26 tab bar (the artwork is taller than the window, so the extra space stays black).
