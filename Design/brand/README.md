# Brand study

Open `/brand/` on the [design preview](../README.md) for the eyes, Oko wordmark, app icon options, hello animation, and small marks. `mark.js` and `shapes.js` are shared by the studies and public site. `favicon.svg` and `eyes-small.svg` supply the site's static marks. `share-card.html` is the picture a link to the site shows in chats and feeds; `share-card.png` is its 1200 × 630 render (a screenshot of `.card` at 1× scale), which the site serves at `/share-card.png`. Render it again after changing the card.

The wordmark spells Oko. A website built with another display name uses the eyes until there is matching wordmark artwork.

The Mac target bundles `Configuration/Assets.xcassets`: `AppIcon` for Finder and `MenuBarEyes` as a monochrome template tinted by macOS. To refresh them after an artwork change, export the signature kit, then run `python3 scripts/generate-app-icons.py` with `rsvg-convert` installed. Normal Xcode builds use the checked-in assets.
