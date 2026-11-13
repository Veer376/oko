import json
import subprocess
from pathlib import Path

root=Path(__file__).resolve().parent
repo=root.parents[2]
j=json.loads((root/'analysis.json').read_text())
cases={
 '6064E49D-2C6C-44C4-A528-D0149327B92B': (
    'evidence_gap','Zero-frame short recording was classified as localInference',
    'Trace shows release at +0.312 s, stopped capturedFrames=0, provider connected at +0.347 s, and localInference at +0.354 s. There is no microphoneFirstFrames event. Five retained invocations share this signature. Permission is granted. The actual no-frame condition is established; the exact failure-producing deployed code is not identified.',
    'Use a deterministic recorder fixture with delayed engine readiness/first frames and release at 100–1000 ms. Assert empty recordings do not invoke inference and return a truthful recoverable outcome. Verify deployed build identity before claiming the current empty-capture guard fixes the historical path.'),
 'D8F0885F-09EB-4BBC-97E4-E6F5D2A84477': (
    'efficiency_latency','First speech was delayed 267.754 seconds after input dispatch before a speakable phrase',
    'Hold 3.453 s; transcript 3.548 s; input dispatch 3.593 s; first answer marker 271.273 s; phrase 271.347 s; first PCM 271.472 s; playback 271.780 s. openai-native/high is recorded. No CUA toolReceived marker occurs in this invocation. First speech onset is an application callback, not independent acoustic evidence.',
    'Correlate provider request-sent, first provider event, reasoning/tool activity, commentary text and phrase enqueue markers. Distinguish service/network wait from local phrase policy; do not infer pure model inference time. Compare the same safe task/settings before any optimization.'),
 'DB4833F8-BB07-4AC6-B51E-750454915DCB': (
    'recovery_goal_stop','Agent ran silently for 137 seconds before Stop after multiple tool failures',
    'Hold 2.782 s; input dispatch 2.952 s; 18 CUA tool calls, three host failures (two not_dispatched, one unknown). No phrase/PCM/playback marker. Speech cancelled at +137.061 s, run cancelled +137.102 s. Native journal records refusal, uncertain press_key/provider error, JS rejection, then host_stop revoke and cleanup. Native selection is incomplete; successful UI effects and original task goal were not inspected.',
    'On a safe signed fixture with an independent effect counter, reproduce native refusal, uncertain delivery and JS rejection separately. Check recovery does not repeat uncertain effects, Stop fences input, and a progress/silence policy is triggered from actual user-visible work. No personal app actions or regression run were performed.')
}
for ident,(category,summary,cause,proposal) in cases.items():
 if ident.startswith('D8F0885F'):
  # A prior, deeper review already owns this case; aggregate findings link to it.
  continue
 r=next(r for r in j['records'] if r['id']==ident)
 directory=repo/'evaluations/interaction-reviews'/ident
 finding=json.loads((directory/'findings.json').read_text())
 text=f'''# Interaction forensic review: {ident}

**Review state:** metadata analysis complete; UI/user-goal verdict unavailable
**Review processing status:** unreviewed
**Evidence window:** {r['local']} IST, 2026
**Source revision:** 12b9d68 at analysis; deployed commit unknown
**Collection completeness:** frozen app metadata export complete; historical retention/build and native-journal limitations remain

## 1. Original objective and independent success oracle

Review startup-to-speech timing and failure evidence. Original private request/target was not read. Independent user-goal oracle unavailable. No live replay or personal app action.

## 2. Evidence inventory and provenance

- E1: evaluations/latency-reviews/2026-11-09/metadata-snapshot/manifest.json and its event file, interaction {ident}. App-origin lifecycle telemetry, frozen committed prefixes.
- E2: evaluations/latency-reviews/2026-11-09/analysis.json and supplemental-enums.json. Reproducible derived timings and fixed source-owned enum supplementation.
- E3: evaluations/latency-reviews/2026-11-09/report.md. Aggregate context, retention/source anchors and competing explanations.
- E4 (DB4833F8 only): cua-DB4833F8.json and cua-native-summary.json. Metadata-only native reader output; rotation/open-capture flags retained.

## 3. Ordered action timeline

| Offset seconds | Event |
| ---: | --- |
'''
 selected={'shortcutPressed','shortcutReleased','voicePreparing','microphoneEngineStarted','microphoneFirstFrames','transcriptionConnected','transcriptionCompleted','codexSubmitted','inputDispatched','firstReasoningEvent','firstToolActivity','firstAnswerReceived','speechFirstPhraseReady','speechFirstAudio','playbackStarted','speechCancelled','interactionFailed','runEnded','interactionCompleted'}
 for name,offset in sorted(r['markers'].items(),key=lambda p:p[1]):
  if name in selected:text+=f'| {offset:.3f} | {name} |\n'
 text+=f'''
## 4. Causal analysis

{cause}

Confidence: high in recorded lifecycle symptom; limited in the uninstrumented upstream cause. Competing explanations and counterevidence are explicit in E3. The running binary is not mapped to the checkout; source behavior alone is not deployed verification.

## 5. Semantic and API analysis

Original goal/coreference not measured (private content excluded). No alias or production API change proposed. See Section 10 for a discriminating fixture.

## 6. AX versus screenshot versus hybrid

Not measured: no raw AX/screenshot content read. No representation or token-cost optimization claim. For the native case use independent fixture effects before comparing observation strategies.

## 7. Efficiency and cost

- Recorded tool calls/failures: {r['tool_calls']}/{r['tool_failures']}.
- Timing: Section 3; actual audible onset, pure model inference, tokens, bytes per useful observation and redundant actions not independently measured.
- Measured savings: none. No implementation or A/B experiment performed.

## 8. Other dimensions

| Dimension | Status | Evidence |
| --- | --- | --- |
| Goal semantics and oracle | Not measured | Private request and UI effects excluded |
| Semantic API/discoverability | Not measured | No model code inspected |
| Runtime and delivery | Observed where recorded | E1/E4; admitted/acknowledged is not UI success |
| Native target/focus/AX | Not measured | No independent UI oracle |
| Recovery and Stop | Observed where recorded | E1; cancelled is not failed |
| Observation strategy | Not measured | No AX/screenshot comparison |
| Latency | Observed | Same-launch monotonic intervals |
| Tokens | Not measured | No metering claim |
| Privacy and retention | Observed | Metadata only; E3 records rotation gaps |

## 9. Findings and ranked opportunities

<!-- FINDINGS_STATUS_TABLE_START -->
| Finding | Category | Action status | Summary |
| --- | --- | --- | --- |
| — | — | — | No findings recorded yet |
<!-- FINDINGS_STATUS_TABLE_END -->

## 10. Minimum discriminating next tests

{proposal}

Tests executed: offline aggregation invariants only. Native/signed-hardware/provider tests not run. No fixes or deployments authorized by this review.

## 11. Conclusion

**Independent task verdict:** unavailable. **Timing/failure verdict:** {summary}.
The next action is the targeted observation/test above, not an unverified production correction.

## Revision history

- 2026-11-09: completed the requested metadata timing review; report remains unreviewed for later consideration.
'''
 (directory/'report.md').write_text(text)
 if not finding['findings']:
  subprocess.run(['python3',str(repo/'.agents/skills/interaction-forensics/scripts/report.py'),'add-finding','--interaction',ident,'--category',category,'--confidence','high','--evidence',f'E1: frozen app metadata interaction {ident}; E3 aggregate report','--summary',summary,'--proposal',proposal],check=True)
 subprocess.run(['python3',str(repo/'.agents/skills/interaction-forensics/scripts/report.py'),'init','--interaction',ident],check=True)
 subprocess.run(['python3',str(repo/'.agents/skills/interaction-forensics/scripts/report.py'),'check','--interaction',ident],check=True)
