# Shared scrolling surfaces — 29 October 2026

The panel transcript, notch reader and tool details use one ScrollEdgeFade component. Design/tokens.json owns the ordinary edge height, action edge height, floating control clearance/insets, gradient plateau and shoulder opacity; the deterministic generator exports native constants and matching CSS. Surface color is supplied by the host.

Actions overlay the fades, not their scrolling content. The panel header and Jump to latest stay floating; the tool-copy pill shares FloatingActionPill with the toolbar and notch. The redundant Details heading is removed; arguments/results and Copy behavior remain intact. Short tool output fits its content rather than reserving a full viewport. End padding keeps the last line above its floating control/fade. Fade overlays ignore input/accessibility and own no timers, observers or request state.

Human-message text and attachment rows return to leading alignment inside their existing right-positioned bubble. The approved two-line, right-aligned notch excerpt is unchanged. Actual light/dark screenshots include top/bottom tool scroll positions, panel header/footer fades, notch reader and restored human attachments. Verification and installation identity are recorded alongside them.

The signed candidate was installed and relaunched with its prior bundle retained for rollback. Signature/designated requirement, source inputs, installed hash and one running process were verified. Main’s concurrent files remain unchanged. See installation.json.
