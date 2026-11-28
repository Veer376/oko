# iPhone screenshot handoff

A Back Tap on the iPhone runs a Shortcut called "Ask Oko" that takes a screenshot and sends it to Oko on the Mac. Oko attaches the screenshot and starts listening for the question right away, with no key held.

Server committed 27 Nov 2026; setup window and shortcut export committed 28 Nov 2026. Tested by Aryaveer on a real iPhone, 28 Nov 2026. The on/off switch and the local-network check were added later that day and have unit tests only; they have not been tried from a phone. There is no automated check from a phone.

## How it works

- **Oko runs a small web server on the Mac, only while the switch is on.** The switch is "Receive screenshots from my iPhone" in the setup window. It is off on a Mac where no phone was set up, so nothing listens there. A Mac that already had a phone set up before the switch existed stays on. While on, the server starts when Oko launches, on port 48721, and announces itself on the network with Bonjour (Apple's way of finding devices by name) as `_oko-handoff._tcp`. If it cannot start it tries again every 2 seconds.
- **The Shortcut has three steps:** take a screenshot, convert it to JPEG (quality 0.6, metadata dropped), and POST the file to `/handoff/screenshot` with the token in an `X-Oko-Token` header.
- **Only a caller on a local network is answered.** That means the Mac itself, a home or office network, an iPhone Personal Hotspot, or Tailscale. A caller from a public Internet address is dropped before anything is read.
- **The server checks before it reads the image:** the path, the method, the token, and the size (15 MB at most). The whole request must arrive within 12 seconds. A plain image body and a form upload (`multipart/form-data`) are both accepted.
- **Oko saves the image and starts listening.** The listening is latched: it stays on without a key held. The reply to the phone is sent after listening has started.
- **Tapping Command-Option on the Mac ends listening and sends.** The words and the iPhone screenshot go to the agent as one normal voice turn. The menu bar item "Finish recording" does the same.
- **A second Back Tap while Oko is still listening replaces the screenshot.** Only the newest one is sent.
- The Mac window is not captured for this turn. The iPhone screenshot is the only context.

```
iPhone: Back Tap ─► "Ask Oko" Shortcut ─► screenshot ─► JPEG ─► POST /handoff/screenshot  (token in header)
                                                                    │
Mac: IPhoneHandoffServer      local caller? ─► check path, method, token, size ─► read body ─► take the image out
                                                                    │
     AppCoordinator.receiveIPhoneScreenshot   save as PNG ─► start listening ─► reply 200 "listening"
                                                                    │
user speaks, taps Command-Option ─► transcript + screenshot ─► agent.submit   (a normal voice turn)
```

What the server replies: 200 `listening` (attached, Oko is listening), 200 `updated` (Oko was already listening from a Back Tap; screenshot replaced), 400 `invalid_image` or `empty_body`, 401 `unauthorized` (token missing or wrong), 408 `timeout`, 409 `recording_in_progress` (Oko is recording, finishing or sending another voice turn), 413 `payload_too_large`, 503 `oko_not_ready` (Oko is quitting, or its setup is not finished).

## Setting it up

On the Mac, the menu bar item **iPhone Shortcut…** opens the setup window (the item appears once Oko's own setup is done).

1. **Turn on "Receive screenshots from my iPhone".** Until it is on, the rest of the window is dimmed and the status reads "Off". Then check the status dot: green with "Port 48721" means the server is listening, orange "Starting…" means it is not yet.
2. **Pick a Connection Address.** Oko lists the addresses it finds: the Mac's IP on Wi-Fi or on an iPhone Personal Hotspot, its Bonjour name (`<name>.local`), and a Tailscale address if one exists. **Refresh** looks again. The chosen address is written into the shortcut.
3. **Install the shortcut.** Scan the QR code with the iPhone Camera: the phone downloads a signed "Ask Oko" shortcut from the Mac, with the address and token already filled in. Or use **Download** (saves the file) or **AirDrop**.
4. **On the iPhone:** Settings → Accessibility → Touch → Back Tap → Double Tap or Triple Tap → Ask Oko.
5. **Use it:** Back Tap, speak, then tap Command-Option on the Mac.

The window also shows the token (hidden until the eye button is pressed), with **Copy** and **Regenerate**. After Regenerate the old shortcut is refused; install it again.

## What is sent and where it is kept

- **What the phone sends:** one JPEG and the token, over plain HTTP. Nothing is encrypted in transit.
- **Network scope:** while the switch is on, the server listens on port 48721 on every network connection the Mac has (Wi-Fi, hotspot, Tailscale), and answers only callers whose address is a local one: `10.x`, `172.16` to `172.31`, `192.168.x`, `169.254.x`, `100.64` to `100.127` (Tailscale), the Mac itself, and the matching IPv6 ranges. Anyone on the same Wi-Fi is a local caller. For them the token is the only check on `/handoff/screenshot` and `/handoff/shortcut`.
- **No token needed:** `/handoff/health` answers any local caller with the app name and the port.
- **The token** is 32 random bytes, made on first launch and reused after. It is kept in `~/.oko/handoff.json` (readable by the user only) together with the port and addresses. There is no pairing step beyond installing a shortcut that holds the token.
- **Other places the token ends up:** inside every exported shortcut file, inside the QR code (the download link carries it), and in the AirDrop copy at `<temp>/oko-airdrop/Ask Oko.shortcut`, which Oko deletes when it starts and when it quits.
- **The image** is decoded and saved as PNG at `~/.oko/scratch/Attachments/<id>/image.png`, in a folder only the user can read. It is deleted at once if the turn does not happen: Oko was busy, no words were heard, the recording was cancelled, or a newer screenshot replaced it. If the turn is sent, the image goes to the agent like any attached image and the file stays until it is over 24 hours old; it is removed the next time Oko saves an attachment after that.
- **Diagnostics** record the event, port, reply code and byte count. Not the token, not the image.

## Limits and unknowns

- **Still plain HTTP.** Someone on the same network who can read its traffic can see the token and the screenshot, and could then send Oko an image of their own. Closing this needs the phone to prove it holds the token without sending it, or an encrypted connection; both change the shortcut and need a test on a real phone. Not built.
- **The QR code carries the token.** Anyone who photographs the QR code while it is on screen can install the shortcut.
- **Oko not running:** nothing is listening, so the request fails. What the phone shows then: Not checked.
- **The phone is not told why.** The Shortcut has no step after the upload, so "busy" and "not ready" replies are not shown by it. What iOS itself shows for a failed request: Not checked.
- **Setup not finished:** the reply is 503 and Oko opens its setup window on the Mac.
- **Busy:** a screenshot that arrives during another recording is dropped with 409. It is not queued.
- **Agent already answering:** the handoff starts like a normal shortcut press. What happens to the running answer: Not checked.
- **One address per shortcut.** If the Mac's IP changes, the shortcut stops reaching it until it is installed again. The Bonjour name needs a network where `.local` names resolve. Phone and Mac must be on a network where the phone can reach that address; on plain Wi-Fi that means the same network.
- **No words heard:** the screenshot is deleted and nothing is sent.
- **How long Oko keeps listening** if Command-Option is never tapped: Not checked.
- **Signing** runs `/usr/bin/shortcuts sign --mode anyone` on the Mac. Whether that needs the Internet or an Apple account: Not checked. If it fails, the window shows the error and the QR download replies 500.
- **macOS local network permission:** `Info.plist` carries the explanation text. When macOS asks, and what happens if the user says no: Not checked.
- **Tests:** eight unit tests cover request parsing, the token comparison, chunked and form bodies, the token file, the switch's starting state, and which callers count as local. Nothing automated covers the live server, the Oko turn, the shortcut file or the setup window.

## Code

`Sources/Context/IPhoneHandoffServer.swift` (token file, HTTP parsing, server), `Sources/Context/IPhoneShortcutExporter.swift` (addresses, shortcut file, signing, QR code), `Sources/Presentation/IPhoneHandoffSetupView.swift` and `IPhoneHandoffWindowController.swift` (setup window), `Sources/AppCoordinator.swift` (`receiveIPhoneScreenshot`, `beginRecording`, the `.handoff` gesture), `Sources/Context/AttachmentStore.swift` (image file and the 24-hour cleanup), `Sources/OkoApp.swift` (menu item), `Configuration/Info.plist` (local network keys), `Tests/Context/IPhoneHandoffServerTests.swift`.
