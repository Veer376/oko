# Oko website

Vite builds the landing page, its simulated demos, and the three information pages from plain HTML, CSS and JavaScript. Run from the repository root with Node 24:

```sh
npm ci --prefix Website
npm run dev --prefix Website
npm run check --prefix Website
npm run preview --prefix Website
```

`Website/dist/` is the static release. Vite uses `APP_DISPLAY_NAME` from [Brand.xcconfig](../Configuration/Brand.xcconfig) and packages just the shared assets listed in [shared-assets.mjs](scripts/shared-assets.mjs). To preview another name, prefix the command with `APP_DISPLAY_NAME="Candidate Name"`.

The private [website repository](https://github.com/Veer376/oko-website) is the deployment source. GitHub Actions builds and checks the site on pull requests and pushes to `main`; Vercel runs the same checks when building a deployment. Vercel deploys `main` to [withoko.com](https://withoko.com/). GoDaddy hosts the DNS; `www.withoko.com` redirects to the main domain.

When copying app branding or design updates into that repo, run `node Website/scripts/export.mjs` from the committed native checkout. It prints a temporary directory containing only the website, the deploy config and the shared files needed to build it. Review the export as a normal change in the website repository; preserve its own Git history.

The notch uses the native design's blur and tint profile, with a 40% black undercoat to approximate the extra darkening provided by macOS's HUD material. Short queries reserve 104 px, so the material transition has room and the reading status does not resize the shell again. Blur applies to the expanded shell and is removed after it closes. The compact notch is black; the full-page curtain is explicitly opaque and never applies backdrop filtering, including during expansion. A resize observer fits the shell when text wraps or fonts load. Reduced transparency, increased contrast and browsers without backdrop filtering use solid black.

At mobile widths (820 px and below), demos reserve space above their headings for the expanded notch. On touch devices, action buttons and footer links gain invisible 44 px tap areas; menu rows have a 44 px minimum height. Desktop demo spacing and button dimensions stay unchanged. The intro's visible Skip intro button uses the existing exit path and moves keyboard focus to See the demos.
