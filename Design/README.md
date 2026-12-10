# Oko design

Start with the [signature contract](SIGNATURE.md). This directory owns the interactive studies and shared artwork. The native app implements the production behavior; the [public website](../Website/README.md) copies only the assets it uses.

| Directory | Contents |
| --- | --- |
| [onboarding/](onboarding/README.md) | First-run notch replica and simulated voice setup. |
| [notch/](notch/README.md) | Notch and floating panel together: conversation states, event bursts, requests, attachments, composer, commands, material, and the [listening glow](notch/listening-glow.html). |
| [brand/](brand/README.md) | Eyes and wordmark, hello animation, app-icon studies, and static web marks. |
| [eyes/](eyes/README.md) | Independent eye study: states, tool gestures, acts, expressions, the signal light, product-size specimens, engine, and parity fixtures. |
| [icons/](icons/README.md) | Independent icon study: artwork, hover feedback, live motion, action swaps, Copy result states, and attachment icons. |
| [cursor/](cursor/index.html) | Native cursor finishes, palettes and pointing gestures with a fixed 3.5 pt corner radius, white hairline and smoked label. The [earlier geometry study](cursor/geometry.html) preserves the original dart and eye orb. |
| [present/](present/index.html) | Live screen-presentation simulator (`say`, `ring`, `frame`, `arrow`, `point`, `clear`) with beat-synced draw-in, Beat-TTL dimming, smoked-glass pills, and scroll/barge-in edge cases. [present/ideas/](present/ideas/index.html) loops proposed stroke ideas on mock screens, each with what it needs to reach the app; its [stroke lab](present/ideas/stroke.html) tunes the shared pen and copies it out as Swift. [present/canvas/](present/canvas/README.md) renders the [canvas functions](../docs/oko-alive/canvas.md) the model writes to build visuals, for the specimens and the eval viewer. |
| [observability/](observability/README.md) | Agent observability dashboard: overview, turns and the turn timeline over made-up turns. |
| [kit/](kit/README.md) | Portable exports and replay fixtures for other platforms. |
| [installer/](installer/README.md) | The disk image window: artwork rendered by `scripts/render-dmg-artwork.swift`, and a screenshot of the real Finder window. |

Run the `design` configuration in `.claude/launch.json` or run this from the repository root:

```sh
python3 -m http.server 4173 --bind 127.0.0.1 --directory Design
```

Open `http://127.0.0.1:4173/` for the design index. The main studies have their own entry points: `/icons/`, `/eyes/`, and `/notch/`. Onboarding, brand, and the notch material study remain at `/onboarding/`, `/brand/`, and `/notch/glass.html`.

## Prototype first

Start a new visual or interaction change in the study that owns it. Implement icon artwork and feedback in `icons/`, eye behavior in `eyes/`, and composed notch or floating panel behavior in `notch/`. Keep the notch and panel scenarios together so a change can be checked on both surfaces.

Exercise the relevant states at product size, including keyboard focus, cancellation, failure and motion preferences. Then port the verified behavior to the native owner, update its contract, and run the affected native tests. Browser studies use synthetic content; `Sources/` remains authoritative for production behavior and signed-app acceptance is separate.

Shared tokens remain in `tokens.json`. `study.css` owns only the common study typography and navigation; each folder owns its page, styles, controls, and documentation. Consumers import the shared icon and eye implementations rather than maintaining local copies.

[tokens.json](tokens.json) is the source for the native tokens, [oko.css](oko.css), and [signature.css](signature.css). After a token change, run `python3 scripts/generate-design-tokens.py` from the repository root. For icon and eye changes, use the commands in their respective READMEs.
