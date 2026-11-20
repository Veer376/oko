# Computer use open issues

## The invocation screenshot can't be clicked

Every turn sends the screenshot taken at the key press: a 2560 × 1600 PNG of about 650 KB and 4,900 input tokens (20 November). The model can see it but can never click from it. A coordinate click only accepts a look taken through the driver: the click carries that look's capture ID, and the driver refuses it for another window, size or session, or once the capture expires ([API.md](API.md)). So to act, the model must look again, and the window choice and checks it relies on already live in the driver.

When computer use reaches the harness, decide whether the turn's screenshot should come from the driver instead: one capture that is both context and clickable ([PLAN.md, step 7](PLAN.md#7-better-first-look)). Until then it is context only, so shrinking it to a 1280 JPEG and dropping earlier ones from history cannot affect clicks. If it does come from the driver, let the driver scale it (`max_dimension`), because a JPEG read may lack the capture ID that coordinates need.
