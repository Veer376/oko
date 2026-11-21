# Computer use open issues

## Computer-use screenshots inflate later turns

On 21 November, “Can you point to the videos?” sent 3.42 MB. Three screenshots from the previous turn’s computer-use results accounted for 93% of the request. The reused WebSocket took 62 seconds from local send completion to `response.created`, with a TCP retransmission logged during the wait. A larger request on the same socket reached `response.created` in 2.19 seconds earlier. The extra images increased the payload, and the long wait also needs a separate first-response deadline.

Keep screenshots available throughout the active tool loop. Once a new user turn starts, omit earlier computer-use images from outgoing model history. Retain tool text and a short description of what each call inspected or attempted, what it observed, and what outcome was confirmed. Request a fresh look when pixels are needed again. Verify that follow-ups retain context without repeatedly inspecting the same screen.

## The invocation screenshot can't be clicked

Every turn sends the screenshot taken at the key press: a 2560 × 1600 PNG of about 650 KB and 4,900 input tokens (20 November). The model can see it but can never click from it. A coordinate click only accepts a look taken through the driver: the click carries that look's capture ID, and the driver refuses it for another window, size or session, or once the capture expires ([API.md](API.md)). So to act, the model must look again, and the window choice and checks it relies on already live in the driver.

When computer use reaches the harness, decide whether the turn's screenshot should come from the driver instead: one capture that is both context and clickable ([PLAN.md, step 7](PLAN.md#7-better-first-look)). Until then it is context only, so shrinking it to a 1280 JPEG and dropping earlier ones from history cannot affect clicks. If it does come from the driver, let the driver scale it (`max_dimension`), because a JPEG read may lack the capture ID that coordinates need.
