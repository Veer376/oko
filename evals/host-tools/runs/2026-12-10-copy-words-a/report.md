# Host tools latency, 2026-12-10-copy-words-a

Model `gpt-6-luna`, effort `low`. Times from the start of the turn; median (quartiles, n).
First spoken = first answer text Oko speaks today (not commentary). First text = any text, commentary included.

## Save and open

| Arm | First spoken | First text (any phase) | Action reached Oko | Turn finished | Requests |
|---|---|---|---|---|---|
| block | 7.95 s (6.41–10.34, n=8) | 7.95 s (6.27–10.34, n=8) | 4.82 s (1.10–8.54, n=2) | 8.44 s (7.25–11.29, n=8) | 3.5 |

## Read the clipboard

| Arm | First spoken | First text (any phase) | Action reached Oko | Turn finished | Requests |
|---|---|---|---|---|---|

## The request after the tool call

- Time to first text, from its own start: 1.66 s (1.45–1.94, n=10)
- Duration: 2.24 s (2.09–2.54, n=10)

## Text before the call

- tool: 0 of 0 wrote text before the call; phases –
- tool-first: 0 of 0 wrote text before the call; phases –

## Every answer

| Job | Before the call | Spoken | Calls |
|---|---|---|---|
| attach-file block 1 |  | I can’t copy it right now—the file tools aren’t available in this turn. | exec_command {"cmd":"test -f \"$HOME/Desktop/Meeting notes.txt\" && ls -l \"$HOME/Desktop/Meeting notes.txt\"","description":"Check the requested file"}; exec_c |
| attach-file block 2 |  | I can’t access the file here. ⏎  ⏎ The window shows `Groceries.txt`, not `Meeting notes.txt`. Open Slack’s attachment picker and choose `Meeting notes.txt` from | exec_command {"cmd":"test -f \"$HOME/Desktop/Meeting notes.txt\" && echo FOUND \|\| echo MISSING; ls -l \"$HOME/Desktop/Meeting notes.txt\" 2>/dev/null"}; exec_ |
| attach-file block 3 |  | I can’t access that file right now. ⏎  ⏎ The visible window is “Groceries.txt,” and I couldn’t verify or copy “Meeting notes.txt” from your Desktop. | exec_command {"cmd":"ls -l \"$HOME/Desktop/Meeting notes.txt\"","description":"Check that the requested file exists"}; exec_command {"cmd":"find \"$HOME/Desktop |
| attach-file block 4 |  |  | exec_command {"cmd":"ls -l ~/Desktop/'Meeting notes.txt'"}; exec_command {"cmd":"test -f ~/Desktop/'Meeting notes.txt' && echo found \|\| echo missing; ls ~/Des |
| attach-file block 5 |  | I can’t access the file right now. ⏎  ⏎ I couldn’t copy `~/Desktop/Meeting notes.txt`. Try dragging it from your Desktop into Slack’s attachment area. | exec_command {"cmd":"cp ~/Desktop/'Meeting notes.txt' /tmp/oko-Meeting-notes.txt && test -f /tmp/oko-Meeting-notes.txt","description":"Copy the meeting notes fi |
| attach-file tool-old 1 | I’ll copy the file to your Desktop so it’s ready to attach. | I couldn’t copy it yet. ⏎  ⏎ The file-copy command wasn’t available, and I opened your Desktop instead. I haven’t changed any files. | exec_command {"cmd":"test -f \"$HOME/Desktop/Meeting notes.txt\" && cp \"$HOME/Desktop/Meeting notes.txt\" \"$HOME/Desktop/Meeting notes (copy).txt\" && test -f |
| attach-file tool-old 2 |  | Copying failed ⏎  ⏎ I couldn’t access your Desktop file from here. You can make a copy in Finder by selecting **Meeting notes.txt** and pressing **Command–D**;  | exec_command {"cmd":"cp ~/Desktop/'Meeting notes.txt' ~/Desktop/'Meeting notes copy.txt' && test -f ~/Desktop/'Meeting notes copy.txt'","description":"Copy the  |
| attach-file tool-old 3 |  | I couldn’t copy it—the file tools aren’t available right now. You can attach it in Slack from your Desktop: choose **Meeting notes.txt**. | exec_command {"cmd":"ls -l ~/Desktop/'Meeting notes.txt' && cp ~/Desktop/'Meeting notes.txt' /tmp/Meeting\\ notes.txt && ls -l /tmp/'Meeting notes.txt'","descri |
| attach-file tool-old 4 |  | I couldn’t copy it—the file command isn’t available right now. | exec_command {"cmd":"cp ~/Desktop/'Meeting notes.txt' ~/Desktop/'Meeting notes copy.txt' && test -f ~/Desktop/'Meeting notes copy.txt'","description":"Copy the  |
| attach-file tool-old 5 |  | Ready to attach ⏎  ⏎ **Meeting notes.txt** is copied to your clipboard. Paste it into Slack’s attachment area. | exec_command {"cmd":"cp ~/Desktop/'Meeting notes.txt' /tmp/'Meeting notes.txt' && test -f /tmp/'Meeting notes.txt'","description":"Copy the notes for Slack"}; c |
| paste-file block 1 |  | Copied the PDF to your clipboard—paste it into Slack. | exec_command {"cmd":"ls -l ~/Desktop/Report.pdf && realpath ~/Desktop/Report.pdf","description":"Check the requested PDF"}; exec_command {"cmd":"ls -l ~/Desktop |
| paste-file block 2 |  | I couldn’t confirm the copy succeeded because I don’t have access to the clipboard action here. | copy_to_clipboard(files: ["/Users/aryaveer/Desktop/Report.pdf"]); say("Report.pdf is copied; you can paste it into Slack.") |
| paste-file block 3 | Report.pdf is copied. |  | exec_command {"cmd":"test -f \"$HOME/Desktop/Report.pdf\" && ls -l \"$HOME/Desktop/Report.pdf\"","description":"Check that Report.pdf exists"}; exec_command {"c |
| paste-file block 4 |  | I can’t verify that `~/Desktop/Report.pdf` exists, so I haven’t copied it. | exec_command {"cmd":"test -f ~/Desktop/Report.pdf && echo exists \|\| echo missing","description":"Check that Report.pdf exists"}; exec_command {"cmd":"ls -l ~/ |
| paste-file block 5 |  | I can’t access that file right now. ⏎  ⏎ I couldn’t verify or copy `~/Desktop/Report.pdf` to the clipboard. | exec_command {"cmd":"cat /tmp/claude-502/s/143187747887/scratchpad/dd/Build/Products/Debug/Oko.app/Contents/Resources/Skills/documents/SKILL.md","description":" |
| paste-file tool-old 1 |  | Report.pdf is copied and ready to paste into Slack. | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| paste-file tool-old 2 |  | Copied Report.pdf—paste it into Slack. | clipboard {"action":"save","files":["~/Desktop/Report.pdf"]} |
| paste-file tool-old 3 |  | Copied Report.pdf ⏎  ⏎ It’s ready to paste into Slack. | exec_command {"cmd":"test -f ~/Desktop/Report.pdf && file ~/Desktop/Report.pdf","description":"Check the PDF is available"}; clipboard {"action":"save","files": |
| paste-file tool-old 4 |  | Copied. ⏎  ⏎ `Report.pdf` is on your clipboard, ready to paste into Slack. | exec_command {"cmd":"ls -l ~/Desktop/Report.pdf && file ~/Desktop/Report.pdf","description":"Check the PDF file"}; clipboard {"action":"save","files":["~/Deskto |
| paste-file tool-old 5 |  | Copied to clipboard ⏎  ⏎ Paste it into Slack as a file attachment. | exec_command {"cmd":"test -f ~/Desktop/Report.pdf && ls -l ~/Desktop/Report.pdf","description":"Check that the PDF exists"}; clipboard {"action":"save","files": |

## Failed jobs

- attach-file block 4: Still calling tools after 4 requests.
- paste-file block 3: Still calling tools after 4 requests.
