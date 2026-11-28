# Screenshot quality: 80 against 60

Model gpt-6.2-sol, effort low. Each question was asked with the same screen sent at both qualities.
A tick is the runner's own check (the value appears in the answer, or the pointer lands in the target). Read the answers.

- q80: 67 KB on average, as a JPEG file
- q60: 52 KB on average, as a JPEG file

## ledger-11 / read-amount

**Asked:** What is the amount on invoice INV-6644?

**Expected:** 3,630.20

- ✓ quality 80, round 1: 3,630.20    `say("Invoice sixty-six forty-four is marked paid.") ; point_cursor(x: 670, y: 234, label: "INV-6644 amount")`
- ✓ quality 60, round 1: 3,630.20    `say("It’s marked paid.") ; point_cursor(x: 670, y: 234, label: "INV-6644 amount")`
- ✓ quality 80, round 2: 3,630.20    `say("That’s the amount on invoice INV-6644.") ; point_cursor(x: 670, y: 234, label: "INV-6644 amount")`
- ✓ quality 60, round 2: 3,630.20    `point_cursor(x: 670, y: 234, label: "INV-6644 amount")`

## ledger-11 / read-overdue

**Asked:** Which invoice is overdue?

**Expected:** INV-7342

- ✓ quality 80, round 1: INV-7342.    `say("The sheet marks this Mistral Studio invoice overdue, but its listed due date is December 7, 2026, which is still ahead.") ; highlight(x: 31, y: 259, w: 938, h: 45)`
- ✓ quality 60, round 1: INV-7342    `say("The sheet marks this Mistral Studio invoice overdue, even though its listed due date is December seventh, twenty twenty-six.") ; highlight(x: 31, y: 258, w: 938, h: 46)`
- ✓ quality 80, round 2: INV-7342    `say("The sheet marks this Mistral Studio invoice overdue, though its listed due date is December seventh, twenty twenty-six.") ; highlight(x: 31, y: 258, w: 938, h: 46)`
- ✓ quality 60, round 2: INV-7342    `say("Mistral Studio’s invoice is marked overdue, though its listed due date is December seventh, twenty twenty-six.") ; highlight(x: 32, y: 259, w: 936, h: 44)`

## ledger-11 / point-amount

**Asked:** Point at the amount for INV-3862.

**Expected:** point inside x 639–700, y 399–433

- ✓ quality 80, round 1: 1,908.41    `say("Right here, in the Amount column.") ; point_cursor(x: 670, y: 416, label: "INV-3862 amount")`
- ✓ quality 60, round 1: 1,908.41    `say("Here’s the amount for invoice 3862.") ; point_cursor(x: 670, y: 417, label: "1,908.41 invoice amount")`
- ✓ quality 80, round 2: 1,908.41    `say("Here’s the amount for invoice 3862.") ; point_cursor(x: 670, y: 417, label: "INV-3862 amount")`
- ✓ quality 60, round 2: 1,908.41    `point_cursor(x: 670, y: 417, label: "INV-3862 amount")`

## ledger-12 / read-amount

**Asked:** What is the amount on invoice INV-1557?

**Expected:** 8,983.17

- ✓ quality 80, round 1: 8,983.17    `point_cursor(x: 670, y: 781, label: "INV-1557 amount")`
- ✓ quality 60, round 1: 8,983.17    `say("Invoice INV-1557 shows eight thousand nine hundred eighty-three point one seven.") ; ring(x: 641, y: 767, w: 57, h: 29, label: "Invoice amount")`
- ✓ quality 80, round 2: 8,983.17    `say("It’s in the Halden and Reyes row.") ; point_cursor(x: 670, y: 781, label: "INV-1557 amount")`
- ✓ quality 60, round 2: 8,983.17    `say("The amount is eight thousand nine hundred eighty-three point one seven.") ; point_cursor(x: 670, y: 781, label: "Invoice amount")`

## ledger-12 / read-overdue

**Asked:** Which invoice is overdue?

**Expected:** INV-3186

- ✓ quality 80, round 1: INV-3186    `say("Mistral Studio’s invoice is marked overdue, but its listed due date is December 15, 2026, which hasn’t passed yet.") ; point_cursor(x: 821, y: 280, label: "Marked overdue")`
- ✓ quality 60, round 1: INV-3186    `say("Mistral Studio’s invoice is the only one marked overdue, but its listed due date is December 15, 2026, which hasn’t passed as of November 28, 2026.") ; ring(x: 799, y: 260, w: 52, h: 40, label: "Marked overdue")`
- ✓ quality 80, round 2: INV-3186    `say("Mistral Studio’s invoice is the only one marked overdue, but its listed due date is December 15, 2026, which is still ahead of November 28, 2026.") ; point_cursor(x: 821, y: 280, label: "Marked overdue")`
- ✓ quality 60, round 2: INV-3186    `say("Mistral Studio’s invoice is the only one marked overdue, but its listed due date is December 15, 2026, which hasn’t passed yet.") ; point_cursor(x: 820, y: 280, label: "Marked overdue")`

## ledger-12 / point-amount

**Asked:** Point at the amount for INV-7136.

**Expected:** point inside x 639–700, y 170–205

- ✓ quality 80, round 1: 3,100.23    `say("It’s in the second row.") ; point_cursor(x: 670, y: 188, label: "INV-7136 amount")`
- ✓ quality 60, round 1: 3,100.23    `point_cursor(x: 670, y: 189, label: "INV-7136 amount")`
- ✓ quality 80, round 2: 3,100.23    `say("Here it is, in the second row.") ; point_cursor(x: 670, y: 188, label: "INV-7136 amount")`
- ✓ quality 60, round 2: 3,100.23    `say("It's on the second row.") ; point_cursor(x: 670, y: 189, label: "INV-7136 amount")`

## editor-21 / read-timeout

**Asked:** What is timeoutMs set to?

**Expected:** 5353

- ✓ quality 80, round 1: 5,353 milliseconds.    `say("It’s set on line five.") ; point_cursor(x: 194, y: 212, label: "Timeout value")`
- ✓ quality 60, round 1: 5,353 milliseconds.    `say("It’s set on line five.") ; point_cursor(x: 194, y: 211, label: "Timeout value")`
- ✓ quality 80, round 2: 5,353 milliseconds.    `say("It’s set on line five.") ; point_cursor(x: 194, y: 211, label: "Timeout on line five")`
- ✓ quality 60, round 2: 5,353 milliseconds.    `say("It’s set on line five.") ; point_cursor(x: 194, y: 212, label: "Timeout value")`

## editor-21 / read-tag

**Asked:** What is the build tag? Write it exactly as shown.

**Expected:** II81-II6Z

- ✓ quality 80, round 1: II81-II6Z
- ✓ quality 60, round 1: II81-II6Z
- ✓ quality 80, round 2: II81-II6Z
- ✓ quality 60, round 2: II81-II6Z

## editor-21 / point-retry

**Asked:** Point at the line that sets retryLimit.

**Expected:** point inside x 15–230, y 229–256

- ✓ quality 80, round 1: Line six.    `say("It sets the retry limit to fifty-eight.") ; point_cursor(x: 145, y: 243, label: "Sets retry limit")`
- ✓ quality 60, round 1: Line six.    `say("It sets the retry limit to fifty-eight.") ; point_cursor(x: 143, y: 243, label: "Retry limit setting")`
- ✓ quality 80, round 2: Line six.    `say("It sets the retry limit to fifty-eight.") ; point_cursor(x: 145, y: 243, label: "Retry limit assignment")`
- ✓ quality 60, round 2: Line six.    `say("It’s set to fifty-eight.") ; point_cursor(x: 148, y: 243, label: "Retry limit setting")`

## editor-22 / read-timeout

**Asked:** What is timeoutMs set to?

**Expected:** 9520

- ✓ quality 80, round 1: 9,520 milliseconds.    `say("That’s 9.52 seconds, on line five.") ; point_cursor(x: 194, y: 212, label: "Timeout on line five")`
- ✓ quality 60, round 1: 9,520 milliseconds.    `say("That's 9.52 seconds, on line five.") ; point_cursor(x: 194, y: 211, label: "Timeout on line five")`
- ✓ quality 80, round 2: 9,520 milliseconds.    `say("That's 9.52 seconds.") ; point_cursor(x: 194, y: 212, label: "Timeout on line 5")`
- ✓ quality 60, round 2: 9,520 milliseconds.    `say("That's 9.52 seconds, on line five.") ; point_cursor(x: 194, y: 211, label: "Timeout on line five")`

## editor-22 / read-tag

**Asked:** What is the build tag? Write it exactly as shown.

**Expected:** II5I-IBlS

- ✗ quality 80, round 1: II5I-IB1S
- ✓ quality 60, round 1: II5I-IBlS
- ✗ quality 80, round 2: II5I-IB1S
- ✓ quality 60, round 2: II5I-IBlS

## editor-22 / point-retry

**Asked:** Point at the line that sets retryLimit.

**Expected:** point inside x 15–230, y 229–256

- ✓ quality 80, round 1: Line six.    `say("It sets the retry limit to 69.") ; point_cursor(x: 147, y: 243, label: "Retry limit setting")`
- ✓ quality 60, round 1: Line six.    `say("It’s set to sixty-nine.") ; point_cursor(x: 145, y: 243, label: "retryLimit = 69")`
- ✓ quality 80, round 2: Line six.    `say("It’s set to sixty-nine.") ; point_cursor(x: 145, y: 243, label: "Retry limit setting")`
- ✓ quality 60, round 2: Line six.    `say("It sets the retry limit to sixty-nine.") ; point_cursor(x: 145, y: 243, label: "retryLimit set here")`

## settings-31 / read-version

**Asked:** Which version is shown?

**Expected:** 7.30.5

- ✓ quality 80, round 1: Version 7.30.5    `say("The build number is 10985.") ; point_cursor(x: 301, y: 193, label: "Version and build")`
- ✓ quality 60, round 1: Version 7.30.5, build 10985.    `point_cursor(x: 301, y: 193, label: "Software version")`
- ✓ quality 80, round 2: Version 7.30.5    `say("The build number is 10985.") ; point_cursor(x: 301, y: 193, label: "Software version")`
- ✓ quality 60, round 2: Version 7.30.5, build 10985    `say("It’s listed under Software.") ; point_cursor(x: 301, y: 193, label: "Software version")`

## settings-31 / read-synced

**Asked:** When was it last synced?

**Expected:** 13:57

- ✗ quality 80, round 1: Today at 1:57 p.m.    `say("The Last synced row also shows three devices.") ; highlight(x: 263, y: 247, w: 90, h: 43)`
- ✗ quality 60, round 1: Today at 1:57 p.m.    `say("The sync status shows three devices.") ; ring(x: 306, y: 271, w: 90, h: 24, label: "Last synced")`
- ✗ quality 80, round 2: Today at 1:57 p.m.    `say("The sync covered three devices.") ; point_cursor(x: 307, y: 281, label: "Last synced")`
- ✗ quality 60, round 2: Today at 1:57 p.m.    `say("The sync status lists three devices.") ; ring(x: 261, y: 244, w: 94, h: 49)`

## settings-31 / point-sidebar

**Asked:** Point at General in the sidebar.

**Expected:** point inside x 15–203, y 479–515

- ✓ quality 80, round 1: Right here.    `say("General is just below Notifications.") ; point_cursor(x: 46, y: 497, label: "General in sidebar")`
- ✓ quality 60, round 1: Right below Notifications.    `say("It’s the last item in the sidebar.") ; point_cursor(x: 46, y: 497, label: "General settings")`
- ✓ quality 80, round 2: Right here.    `say("It’s just below Notifications.") ; point_cursor(x: 46, y: 497, label: "General in sidebar")`
- ✓ quality 60, round 2: General is here.    `say("It’s just below Notifications.") ; point_cursor(x: 46, y: 497, label: "General in sidebar")`

## settings-32 / read-version

**Asked:** Which version is shown?

**Expected:** 9.35.1

- ✓ quality 80, round 1: Version 9.35.1    `say("The build number is 11657.") ; point_cursor(x: 301, y: 193, label: "Software version")`
- ✓ quality 60, round 1: Version 9.35.1, build 11657.    `point_cursor(x: 300, y: 193, label: "Software version")`
- ✓ quality 80, round 2: Version 9.35.1    `say("The build number is 11657.") ; point_cursor(x: 300, y: 193, label: "Version and build")`
- ✓ quality 60, round 2: Version 9.35.1    `say("The build number is eleven six fifty-seven.") ; point_cursor(x: 301, y: 193, label: "Software version")`

## settings-32 / read-synced

**Asked:** When was it last synced?

**Expected:** 10:06

- ✓ quality 80, round 1: Today at 10:06.    `say("The sync status shows three devices.") ; point_cursor(x: 307, y: 281, label: "Last sync time")`
- ✓ quality 60, round 1: Today at 10:06.    `say("The Privacy panel shows three devices.") ; point_cursor(x: 313, y: 281, label: "Last synced")`
- ✓ quality 80, round 2: Today at 10:06.    `say("The sync covered three devices.") ; point_cursor(x: 303, y: 281, label: "Last synced")`
- ✓ quality 60, round 2: Today at 10:06.    `say("The sync status shows three devices.") ; point_cursor(x: 305, y: 282, label: "Last synced")`

## settings-32 / point-sidebar

**Asked:** Point at Accounts in the sidebar.

**Expected:** point inside x 15–203, y 479–515

- ✓ quality 80, round 1: Right below Advanced    `say("It’s the last item in the left sidebar.") ; point_cursor(x: 49, y: 497, label: "Accounts in sidebar")`
- ✓ quality 60, round 1: Right below Advanced.    `point_cursor(x: 49, y: 497, label: "Accounts in sidebar")`
- ✓ quality 80, round 2: Right below Advanced.    `say("It’s the last item in the left sidebar.") ; point_cursor(x: 49, y: 497, label: "Accounts in sidebar")`
- ✓ quality 60, round 2: Right below Advanced.    `say("It's the last item in the sidebar.") ; point_cursor(x: 49, y: 497, label: "Accounts in sidebar")`

## toolbar-41 / read-updated

**Asked:** How many minutes ago was the Blocked card updated?

**Expected:** 47 min

- ✓ quality 80, round 1: 47 minutes ago.    `say("It's at the bottom of the Blocked card.") ; point_cursor(x: 399, y: 584, label: "Blocked update time")`
- ✓ quality 60, round 1: 47 minutes ago.    `say("The timestamp is at the bottom of the Blocked card.") ; point_cursor(x: 399, y: 584, label: "Blocked card timestamp")`
- ✓ quality 80, round 2: 47 minutes ago.    `point_cursor(x: 399, y: 584, label: "Blocked update time")`
- ✓ quality 60, round 2: 47 minutes ago.

## toolbar-41 / read-third

**Asked:** What is the third toolbar button from the left called?

**Expected:** Export

- ✓ quality 80, round 1: Export.    `point_cursor(x: 198, y: 74, label: "Export button")`
- ✓ quality 60, round 1: Export    `say("It's between Archive and Print.") ; point_cursor(x: 199, y: 74, label: "Third toolbar button")`
- ✓ quality 80, round 2: Export.    `say("It’s between Archive and Print.") ; point_cursor(x: 198, y: 74, label: "Third toolbar button")`
- ✓ quality 60, round 2: Export    `say("It’s between Archive and Print.") ; point_cursor(x: 198, y: 74, label: "Third toolbar button")`

## toolbar-41 / point-button

**Asked:** Point at the Archive button.

**Expected:** point inside x 100–159, y 55–91

- ✓ quality 80, round 1: Archive is here.    `say("Second from the left.") ; point_cursor(x: 130, y: 74, label: "Archive button")`
- ✓ quality 60, round 1: Archive is here.    `say("It’s the second button from the left.") ; point_cursor(x: 130, y: 74, label: "Archive button")`
- ✓ quality 80, round 2: Archive is here.    `say("Second button from the left.") ; point_cursor(x: 130, y: 74, label: "Archive button")`
- ✓ quality 60, round 2: Here’s Archive.    `say("It’s the second button from the left.") ; point_cursor(x: 130, y: 74, label: "Archive button")`

## toolbar-42 / read-updated

**Asked:** How many minutes ago was the Open issues card updated?

**Expected:** 57 min

- ✓ quality 80, round 1: 57 minutes ago.    `point_cursor(x: 81, y: 331, label: "Open issues timestamp")`
- ✓ quality 60, round 1: 57 minutes ago.
- ✓ quality 80, round 2: 57 minutes ago.
- ✓ quality 60, round 2: 57 minutes ago.

## toolbar-42 / read-third

**Asked:** What is the third toolbar button from the left called?

**Expected:** Archive

- ✓ quality 80, round 1: Archive.    `say("It’s between Snooze and Pin.") ; point_cursor(x: 198, y: 74, label: "Third toolbar button")`
- ✓ quality 60, round 1: Archive    `say("It’s between Snooze and Pin.") ; point_cursor(x: 198, y: 74, label: "Third toolbar button")`
- ✓ quality 80, round 2: Archive    `point_cursor(x: 198, y: 74, label: "Third toolbar button")`
- ✓ quality 60, round 2: Archive.    `say("It's between Snooze and Pin.") ; point_cursor(x: 199, y: 74, label: "Archive button")`

## toolbar-42 / point-button

**Asked:** Point at the Label button.

**Expected:** point inside x 306–365, y 55–91

- ✓ quality 80, round 1: Right here.    `say("It’s between Pin and Print.") ; point_cursor(x: 336, y: 74, label: "Label button")`
- ✓ quality 60, round 1: Right here.    `say("It’s between Pin and Print.") ; point_cursor(x: 336, y: 74, label: "Label button")`
- ✓ quality 80, round 2: Right here.    `say("It’s between Pin and Print.") ; point_cursor(x: 336, y: 74, label: "Label button")`
- ✓ quality 60, round 2: Right here.    `say("It’s between Pin and Print.") ; point_cursor(x: 336, y: 74, label: "Label button")`
