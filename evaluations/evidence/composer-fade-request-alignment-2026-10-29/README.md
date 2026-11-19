# Composer fade and request paragraph alignment

The request block stays on the right at 80% width. Its paragraph uses leading alignment, so wrapped lines share a left edge instead of drifting left according to line length. Submission retains a two-line excerpt and click-to-expand; live capture still wraps fully. The native reproduction uses the wording in the reported screenshot.

The ordinary panel fade above the composer is 12 points instead of 24. Composer top spacing is 4 instead of 12; protected transcript end spacing is 16 instead of 36. Together these move the fade closer to the input and reduce the blank gap. Floating-action, notch and tool-detail fade profiles remain unchanged. The dedicated panel fade value is generated from portable tokens into native constants and CSS.
