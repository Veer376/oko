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
