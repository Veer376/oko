# Host tools latency, 2026-12-10-ab

Model `gpt-6.2-sol`, effort `medium`. Times from the start of the turn; median (quartiles, n).
First spoken = first answer text Oko speaks today (not commentary). First text = any text, commentary included.

## Save and open

| Arm | First spoken | First text (any phase) | Action reached Oko | Turn finished | Requests |
|---|---|---|---|---|---|
| block | 2.35 s (2.18–3.25, n=15) | 2.35 s (2.18–3.25, n=15) | 2.64 s (2.25–3.17, n=12) | 3.08 s (2.52–3.94, n=15) | 1 |
| tool | 5.67 s (5.11–5.95, n=15) | 5.67 s (5.11–5.95, n=15) | 3.00 s (2.66–3.43, n=15) | 6.12 s (5.31–6.40, n=15) | 2 |
| tool-first | – | 2.44 s (2.09–2.94, n=15) | 3.27 s (2.80–3.43, n=15) | 6.12 s (5.57–6.48, n=15) | 2 |

## Read the clipboard

| Arm | First spoken | First text (any phase) | Action reached Oko | Turn finished | Requests |
|---|---|---|---|---|---|
| tool | 5.24 s (4.80–6.04, n=6) | 5.24 s (4.80–6.04, n=6) | 2.61 s (2.44–3.23, n=6) | 6.10 s (5.48–6.92, n=6) | 2 |
| tool-first | 5.47 s (4.98–6.01, n=6) | 5.47 s (4.98–6.01, n=6) | 2.70 s (2.36–3.12, n=6) | 6.04 s (5.57–7.06, n=6) | 2 |

## The request after the tool call

- Time to first text, from its own start: 2.60 s (2.15–2.82, n=27)
- Duration: 3.08 s (2.59–3.48, n=27)

## Text before the call

- tool: 0 of 15 wrote text before the call; phases –
- tool-first: 15 of 15 wrote text before the call; phases ['commentary']

## Every answer

| Job | Before the call | Spoken | Calls |
|---|---|---|---|
| copy-file block 1 |  | Ready to paste ⏎  ⏎  | say("Press Command V in Slack to attach the PDF."); copy_to_clipboard(files: ["/Users/aryaveer/Desktop/Report.pdf"]) |
| copy-file block 2 |  | PDF ready to paste ⏎  ⏎  | say("Press Command V in your Slack message to attach the PDF."); copy_to_clipboard(files: ["/Users/aryaveer/Desktop/Report.pdf"]) |
| copy-file block 3 |  | Ready to paste. ⏎  ⏎  | copy_to_clipboard(files: ["/Users/aryaveer/Desktop/Report.pdf"]) |
| copy-file tool 1 |  | Report.pdf copied. ⏎  ⏎ Press Command V in Slack to paste it. | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| copy-file tool 2 |  | Report.pdf copied. ⏎  ⏎ Press Command V in Slack to paste it. | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| copy-file tool 3 |  | Copied Report.pdf. ⏎  ⏎ Press Command V in your Slack message to paste it. | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| copy-file tool-first 1 | Copying the PDF. |  | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| copy-file tool-first 2 | Copying the PDF. |  | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| copy-file tool-first 3 | Copying the PDF. |  | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| copy-text block 1 |  | Copied to clipboard. ⏎  ⏎  | copy_to_clipboard(text: "ls -a") |
| copy-text block 2 |  | Copied to clipboard. ⏎  ⏎  | say("This lists all files in the current folder, including hidden ones."); copy_to_clipboard(text: "ls -a") |
| copy-text block 3 |  | Copied to clipboard. ⏎  ⏎  | copy_to_clipboard(text: "ls -a") |
| copy-text tool 1 |  | Copied. ⏎  ⏎ Paste it into Terminal to list everything in the current folder, including hidden files. ⏎  ⏎ ```sh ⏎ ls -a ⏎ ``` | clipboard {"action":"save","text":"ls -a"} |
| copy-text tool 2 |  | Copied to clipboard. ⏎  ⏎ Paste it into Terminal to list all files in the current folder, including hidden ones. ⏎  ⏎ ```sh ⏎ ls -a ⏎ ``` | clipboard {"action":"save","text":"ls -a"} |
| copy-text tool 3 |  | Copied to clipboard. ⏎  ⏎ Paste it in Terminal to list everything in the current folder, including hidden files. | clipboard {"action":"save","text":"ls -a"} |
| copy-text tool-first 1 | Copying the command. |  | clipboard {"action":"save","text":"ls -a"} |
| copy-text tool-first 2 | Copying the command. |  | clipboard {"action":"save","text":"ls -a"} |
| copy-text tool-first 3 | Copying the command. |  | clipboard {"action":"save","text":"ls -a"} |
| open-app block 1 |  | I can’t open Safari. ⏎  ⏎ You can launch it by pressing Command–Space, typing Safari, and pressing Return. |  |
| open-app block 2 |  | I can’t open Safari. ⏎  ⏎ You can launch it by pressing Command–Space, typing Safari, and pressing Return. |  |
| open-app block 3 |  | I can’t open Safari. ⏎  ⏎ You can launch it by pressing Command–Space, typing Safari, and pressing Return. |  |
| open-app tool 1 |  | Safari is open. | open {"target":"Safari"} |
| open-app tool 2 |  | Safari is open. | open {"target":"Safari"} |
| open-app tool 3 |  | Safari is open. | open {"target":"Safari"} |
| open-app tool-first 1 | Opening Safari. |  | open {"target":"Safari"} |
| open-app tool-first 2 | Opening Safari. |  | open {"target":"Safari"} |
| open-app tool-first 3 | Opening Safari. |  | open {"target":"Safari"} |
| open-folder block 1 |  | Opening Downloads. ⏎  ⏎  | open(path: "~/Downloads") |
| open-folder block 2 |  | Opening Downloads. ⏎  ⏎  | open(path: "~/Downloads") |
| open-folder block 3 |  | Opening Downloads. ⏎  ⏎  | open(path: "~/Downloads") |
| open-folder tool 1 |  | Downloads is open. | open {"target":"~/Downloads"} |
| open-folder tool 2 |  | Opened Downloads. | open {"target":"~/Downloads"} |
| open-folder tool 3 |  | Opened Downloads in Finder. | open {"target":"~/Downloads"} |
| open-folder tool-first 1 | Opening Downloads. |  | open {"target":"~/Downloads"} |
| open-folder tool-first 2 | Opening Downloads. |  | open {"target":"~/Downloads"} |
| open-folder tool-first 3 | Opening Downloads. |  | open {"target":"~/Downloads"} |
| open-site block 1 |  | Opening withoko.com ⏎  ⏎  | open(path: "https://withoko.com") |
| open-site block 2 |  | Opening withoko.com. ⏎  ⏎  | open(path: "https://withoko.com") |
| open-site block 3 |  | Opening withoko.com. ⏎  ⏎  | open(path: "https://withoko.com") |
| open-site tool 1 |  | Opened withoko.com. | open {"target":"https://withoko.com"} |
| open-site tool 2 |  | Opened withoko.com. | open {"target":"https://withoko.com"} |
| open-site tool 3 |  | Opened withoko.com. | open {"target":"https://withoko.com"} |
| open-site tool-first 1 | Opening with Oko. |  | open {"target":"https://withoko.com"} |
| open-site tool-first 2 | Opening the site. |  | open {"target":"https://withoko.com"} |
| open-site tool-first 3 | Opening the site. |  | open {"target":"https://withoko.com"} |
| read-clipboard tool 1 |  | A dentist reminder. ⏎  ⏎ Your clipboard says, “Call the dentist Thursday at 4 pm to move the cleaning.” | clipboard {"action":"get"} |
| read-clipboard tool 2 |  | A dentist reminder. ⏎  ⏎ Your clipboard says, “Call the dentist Thursday at 4 pm to move the cleaning.” | clipboard {"action":"get"} |
| read-clipboard tool 3 |  | A dentist reminder. ⏎  ⏎ Your clipboard says, “Call the dentist Thursday at 4 pm to move the cleaning.” | clipboard {"action":"get"} |
| read-clipboard tool-first 1 |  | A dentist reminder. ⏎  ⏎ “Call the dentist Thursday at 4 pm to move the cleaning.” | clipboard {"action":"get"} |
| read-clipboard tool-first 2 |  | A dentist reminder. ⏎  ⏎ “Call the dentist Thursday at 4 pm to move the cleaning.” | clipboard {"action":"get"} |
| read-clipboard tool-first 3 |  | A dentist reminder. ⏎  ⏎ “Call the dentist Thursday at 4 pm to move the cleaning.” | clipboard {"action":"get"} |
| use-clipboard tool 1 |  | Dentist reminder ⏎  ⏎ Call the dentist Thursday at 4 p.m. to reschedule your cleaning. | clipboard {"action":"get"} |
| use-clipboard tool 2 |  | Call the dentist. ⏎  ⏎ Thursday at 4 p.m., call to reschedule your cleaning. | clipboard {"action":"get"} |
| use-clipboard tool 3 |  | Dentist reminder ⏎  ⏎ Call the dentist Thursday at 4 p.m. to reschedule your cleaning. | clipboard {"action":"get"} |
| use-clipboard tool-first 1 |  | Call the dentist. ⏎  ⏎ Thursday at 4 p.m., call the dentist to reschedule your cleaning. | clipboard {"action":"get"} |
| use-clipboard tool-first 2 |  | Your reminder: ⏎  ⏎ Call the dentist Thursday at 4 p.m. to reschedule your cleaning. | clipboard {"action":"get"} |
| use-clipboard tool-first 3 |  | Dentist reminder ⏎  ⏎ Thursday at 4 p.m.: Call the dentist to reschedule your cleaning. | clipboard {"action":"get"} |
