# Oko website

Vite builds the landing page, its simulated demos, the install page and three information pages from plain HTML, CSS and JavaScript. Run from the repository root with Node 24:

```sh
npm ci --prefix Website
npm run dev --prefix Website
npm run check --prefix Website
npm run preview --prefix Website
```

`Website/dist/` contains the pages; Vercel also deploys the root `api/` functions. Vite uses `APP_DISPLAY_NAME` from [Brand.xcconfig](../Configuration/Brand.xcconfig) and packages just the shared assets listed in [shared-assets.mjs](scripts/shared-assets.mjs). To preview another name, prefix the command with `APP_DISPLAY_NAME="Candidate Name"`.

## Tutorials

The "Watch it work" row plays recorded answers from [media/tutorials](media/tutorials): one video and one poster per tutorial, cut from the launch reels without their end cards (720×1280, 30 fps). The row scrolls sideways when the cards do not fit. [tutorials.js](site/tutorials.js) owns the videos: the tutorial in view plays silently, the others pause, and a click on one turns its sound on or off. Under reduced motion nothing plays until it is clicked.

The notch owns the invitation. On `tutorials:watching` with the sound still off, the eyes take the `question` state and the notch asks once; after that it asks only while the pointer is on a tutorial. "Sound on" calls `setSound(true)`, "Not now" ends the asking for the visit, and the offer closes by itself after seven seconds or on `tutorials:left`.

To add a tutorial, add its two files and one `<li class="reel" data-tutorial="…">` in [index.html](index.html).

## Demos

Each demo is one entry in `DEMOS` in [site.js](site/site.js), acted out by the notch on a window of the page when that window is in view.

- **Show me** plays a recording of the app's canvas from [media/demos](media/demos): Oko's real drawing for the question, shortened to its first and last sentences and silent. The notch shows each sentence as the recording reaches it.
- **Guide me** is for the visitor to do. [pen.js](site/pen.js) draws the app's loop around a control of a small simulated recorder; the loop tightens and takes colour as the pointer nears, and the demo waits, as the app does, until that control is clicked.
- **Explain this**, **Write this** and **Do this** are simulated.

The windows are small believable apps (a PDF reader, Mail, Finder, a recorder), styled in [windows.css](site/windows.css). Parts that only set the scene are `aria-hidden`; an element names its icon with `data-icon` and the shared icon set draws it. A window narrower than 470 px drops its side column.

## Waitlist

A saved signup emits `waitlist:joined`. The notch owns the response: it stops any simulated demo and plays the shared eye rig's happy `done` act, which returns to idle. Reduced-motion settings are respected. Failed requests do not celebrate.

The email form posts to `/api/waitlist`. [waitlist.mjs](server/waitlist.mjs) validates requests using standard `Request`/`Response` objects; [supabase-waitlist.mjs](server/supabase-waitlist.mjs) owns storage and the temporary client identifier. [api/waitlist.mjs](../api/waitlist.mjs) supplies Vercel's trusted client IP and allowed origins. A later Next.js route can reuse the handler and storage adapter, changing only that hosting boundary and the form rendering.

Server configuration is listed in [.env.example](.env.example). For local submissions, copy it to `Website/.env.local` and set the database URL, secret key and a random salt of at least 32 characters. `npm run dev` runs the same handler through Vite; `npm run preview` serves static pages only. Production and preview values belong in Vercel's environment settings. `SUPABASE_SECRET_KEY` and `WAITLIST_IP_SALT` are secrets; none of these settings uses the `VITE_` prefix.

The database is a Supabase project on the Free plan. Review or export candidates in its Table Editor under `public.waitlist_entries` (`email`, `created_at`). Signup only records an email; sending invitations is a separate operation. Free projects can pause after inactivity, so check the project's health before sharing a campaign.

The schema lives in [supabase/migrations](supabase/migrations). To provision another project, link it with `supabase link --workdir Website --project-ref <ref>`, then run `supabase db push --workdir Website --linked`. Database checks run with `supabase db query --workdir Website --linked --file supabase/tests/waitlist.sql`; their test rows roll back. `npm run check` runs endpoint tests and verifies the production pages and assets.

Email addresses are normalized and unique. The server-only database function atomically limits each daily, salted IP identifier to five attempts per clock hour; old limit records are purged on subsequent requests. The form includes a honeypot. RLS and table grants prevent API clients from reading or directly writing candidate rows, and public roles cannot call the signup function. Duplicate submissions return the same acknowledgement without changing the original signup date. The endpoint accepts only JSON from configured origins, bounds the body, times out storage requests, and returns a retryable error when storage fails. Origin checks and IP limits reduce casual abuse; they do not verify ownership of an email address.

A separate private repository is the deployment source. GitHub Actions builds and checks the site on pull requests and pushes to `main`; Vercel runs the same checks when building a deployment. Vercel deploys `main` to [withoko.com](https://withoko.com/). GoDaddy hosts the DNS; `www.withoko.com` redirects to the main domain.

When copying app branding or design updates into that repo, run `node Website/scripts/export.mjs` from the committed native checkout. It prints a temporary directory containing only the website, the deploy config and the shared files needed to build it. Review the export as a normal change in the website repository; preserve its own Git history.

The notch uses the native design's blur and tint profile, with a 40% black undercoat to approximate the extra darkening provided by macOS's HUD material. Short queries reserve 104 px, so the material transition has room and the reading status does not resize the shell again. Blur applies to the expanded shell and is removed after it closes. The compact notch is black; the full-page curtain is explicitly opaque and never applies backdrop filtering, including during expansion. A resize observer fits the shell when text wraps or fonts load. Reduced transparency, increased contrast and browsers without backdrop filtering use solid black.

At mobile widths (820 px and below), demos reserve space above their headings for the expanded notch. On touch devices, action buttons and footer links gain invisible 44 px tap areas; menu rows have a 44 px minimum height. Desktop demo spacing and button dimensions stay unchanged. The intro's visible Skip intro button uses the existing exit path and focuses the hero's primary action.

## The install command

`curl -fsSL https://withoko.com/install.sh | bash` stands in the hero, above the footer and on `/download/`. Its text is written once, in [shared-assets.mjs](scripts/shared-assets.mjs), and the script it runs is [scripts/install.sh](../scripts/install.sh), copied into the build. The script asks GitHub for the newest release itself, so a new release needs no change here. `npm run check` fails when a page, the address and the script no longer agree. How a release is made: [docs/BUILDING.md](../docs/BUILDING.md#publish-a-release).
