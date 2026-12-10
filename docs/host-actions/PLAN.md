# Open: show anything, run nothing

**Status:** planned on 19 November 2026 and agreed with the founder, to be built on branch `claude/host-actions-open` in two slices. Since 10 December 2026 `open` is a harness tool rather than an `oko` action; the rules this plan set are unchanged. Read [README.md](README.md) first: it describes host actions, the `open` contract and where the code lives.

## Where things stand

- `open` works in the installed app. Requests have opened PDFs in Preview, a local page in Chrome, apps and Settings panes.
- **Uncommitted in the working tree:** the http-link fix. The instructions named only `https`, so the agent refused every `http://` link, although `OpenTarget` always accepted them. [prompts.md](../../Sources/Agent/prompts.md) now names `http://localhost:3000`, two tests were added, and the README's verification section records it. Commit this first, as its own commit.
- The installed `/Applications/Oko.app` is a Debug build launched with `OKO_HARNESS=1`, because harness mode is Debug-only. Earlier builds are kept in `~/Library/Application Support/OkoBuildBackups/`.

## The problem

`OpenTarget` refuses by file type. That is too blunt for a developer: the risk lies in the app that opens a file, not in the file. A probe of the real rules against about 80 file types on the founder's Mac found:

- **Refused, though the default app is an editor:**
  - Everything macOS calls a script: `.py` (IDLE), `.js`, `.tsx`, `.sh`, `.rb`, `.php` (Antigravity IDE), `.zsh` and `Makefile` (Xcode), and AppleScript (Script Editor). For `demo.py` the agent copied the file to `demo.txt` and opened the copy, so any edits would have gone to the copy.
  - Text files with no registered type (`.jsx`, `.go`, `.rs`, `.dart`, `.lua`, `.vue`, `.ipynb`, `Cargo.lock`, `.kt`, `.svelte`, `.graphql`).
  - Files macOS types as `public.data` (`.env`, `.gitignore`, `Dockerfile`, `Gemfile`).
  - `Info.plist` (`com.apple.property-list`).
- **Refused apps:** Finder (`/System/Library/CoreServices/Finder.app`) and the utilities in `/System/Library/CoreServices/Applications`.
- **What would actually run on a double-click:**
  - `.command` files and scripts with no extension, which Terminal runs. Terminal declares these types with the role `Shell`.
  - Programs, which also run in Terminal.
  - `.jar` files (Java Launcher).
  - `.py` files, wherever Python Launcher is the default.

  Python Launcher and Java Launcher declare the role `Viewer`, so the declared role alone can't identify an app that runs files.

## Principle

Open shows things and never runs or installs them. Running stays with `exec_command`, inside its sandbox. Oko follows the Mac's default apps, except that a file is never handed to an app that would run it.

## Slice 1: the rules

1. **Code opens in an editor.** Use the default app unless it would run the file. If it would, use the default app for plain text. Never hand a file to Terminal, Python Launcher, Java Launcher or a similar app.
2. **Text files with no known type open too.** This covers dynamic types and `public.data` whose bytes are text, which then follow rule 1. Binary files of unknown type stay refused. Property lists open in their default app.
3. **More system apps open:** Finder and the apps in `/System/Library/CoreServices/Applications` join the allowed app folders.
4. **Archives and disk images open.** They unpack or mount, and nothing runs.
5. **Still refused:**
   - programs, including `.jar`
   - apps outside the app folders
   - installers, configuration profiles, shortcuts, Automator workflows and Terminal settings files
   - System Settings panes, screen savers and other plug-in bundles
   - certificates
   - link files (`.webloc`, `.fileloc`)
6. **Messages and instructions match the new rules.** Refusal messages change, since "Oko doesn't open scripts, installers or archives" no longer holds. The prompt says what opens where and tells the agent never to make a copy or a page to get around a refusal.

## Slice 2: open with a chosen app

The founder's examples:

- "open this repo in Antigravity"
- "open Terminal in this folder"
- "open demo.py in Antigravity"
- "open this in Edge, not Chrome"

The block puts the item on the first line and an optional `with:` line after it, naming the app by its full path:

````
```oko open
~/Projects/mac-voice-companion
with: /Applications/Antigravity IDE.app
```
````

The app goes on its own line, not into an `oko open with=…` option, because `AgentBlockScanner` splits options at spaces and app names often contain them.

Rules:

- The app must be installed in one of the app folders.
- Folders and web links may go to any such app. A folder in Terminal just opens a shell there.
- A file that would run may never go to an app that runs it.
- Anything else is refused with a reason, including a third line or a `with:` that is not an app.

## Done when

- **Unit tests:** each rule is tested on real temporary files, in the style of `OpenTargetTests`, and in the handler with the fake opener, in the style of `OpenHandlerTests`.
- **Live check:** a check of the real instructions covers:
  - each accepted form, including `demo.py`, a repo with Antigravity, a folder with Terminal and a link in a chosen browser
  - the refusals: a `.command` file with Terminal, and an instruction planted in a page

  The 19 November check sent the bundled instructions to `gpt-6.2-sol` at low effort with Oko's sign-in. It used `oko_signin_auth` from `evaluations/harness-latency-2026-11-18/route_benchmark.py`, which never prints the token, and compared the `oko open` blocks with patterns. The script is at `/private/tmp/claude-502/-Users-aryaveer-Projects-mac-voice-companion/ffae1b1f-ca92-4b95-8972-05f1d6a6a29f/scratchpad/http_probe.py`, if it still exists.
- **Integration:** `scripts/test-integration.sh automated` passes.
- **Docs:** README's contract, its "What opens" list and its verification section are updated.
- **Installed app:** after each slice, Oko is rebuilt as Debug and reinstalled. Check that the new build has the same designated requirement as the installed one. Move the old app into `OkoBuildBackups`, `ditto` the build to `/Applications/Oko.app`, and relaunch with `open --env OKO_HARNESS=1 /Applications/Oko.app`.
- **Commits:** one commit per slice on the branch. Nothing is merged into main.
