# Oko design

Start with the [signature contract](SIGNATURE.md). This directory owns the interactive studies and shared artwork. The native app implements the production behavior; the [public website](../Website/README.md) copies only the assets it uses.

| Directory | Contents |
| --- | --- |
| [onboarding/](onboarding/README.md) | First-run notch replica and simulated voice setup. |
| [notch/](notch/README.md) | Notch and panel states, control motion, and the glass study. |
| [brand/](brand/README.md) | Eyes and wordmark, hello animation, app-icon studies, and static web marks. |
| [eyes/](eyes/README.md) | Eye animation engine and parity fixture generator. |
| [icons/](icons/README.md) | Icon artwork, motion definitions, generated CSS, and the attachment action-icon study. |
| [kit/](kit/README.md) | Portable exports and replay fixtures for other platforms. |

Run the `design` configuration in `.claude/launch.json` or run this from the repository root:

```sh
python3 -m http.server 4173 --bind 127.0.0.1 --directory Design
```

Open `http://127.0.0.1:4173/onboarding/`, `/notch/`, `/notch/glass.html`, or `/brand/` on that server.

[tokens.json](tokens.json) is the source for the native tokens, [oko.css](oko.css), and [signature.css](signature.css). After a token change, run `python3 scripts/generate-design-tokens.py` from the repository root. For icon and eye changes, use the commands in their respective READMEs.
