# Public website

This directory holds the landing and legal page templates, and the site's scripts and styles. The interactive design studies live in [Design/](../Design/README.md).

Build and preview from the repository root:

```sh
python3 scripts/build-website.py
python3 -m http.server 4174 --bind 127.0.0.1 --directory build/website
```

Serve or deploy `build/website/`. The build renders the HTML and copies only the shared design assets the site needs; it does not publish the design studies.

The native and web builds use `APP_DISPLAY_NAME` from [Brand.xcconfig](../Configuration/Brand.xcconfig). Override it for a preview with `APP_DISPLAY_NAME="Candidate Name" python3 scripts/build-website.py --output build/website-preview`. The site uses that value in its page titles, copy, accessibility labels, and simulated permission prompt. The Oko wordmark is only used with the Oko name.
