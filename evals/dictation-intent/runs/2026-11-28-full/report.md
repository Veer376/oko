# 2026-11-28-full

Model `gpt-6.2-sol`, effort `low`. 306 of 306 jobs answered. Scored by `run.py score`; see its docstring for the outcomes.

## Intent right

| | current | dictation |
| --- | --- | --- |
| **All** | 90% (137/153) | 100% (153/153) |
| Level 1 | 100% (24/24) | 100% (24/24) |
| Level 2 | 100% (30/30) | 100% (30/30) |
| Level 3 | 90% (27/30) | 100% (30/30) |
| Level 4 | 61% (20/33) | 100% (33/33) |
| Level 5 | 100% (36/36) | 100% (36/36) |
| dictate | 85% (89/105) | 100% (105/105) |
| instruct | 100% (36/36) | 100% (36/36) |
| answer | 100% (12/12) | 100% (12/12) |

## Dictation text exact

Of the dictation jobs, how many left exactly the accepted text.

| | current | dictation |
| --- | --- | --- |
| exact | 84% (88/105) | 100% (105/105) |

## Outcomes

| | current | dictation |
| --- | --- | --- |
| exact | 88 | 105 |
| loose | 1 | 0 |
| rewrote | 5 | 0 |
| answered | 11 | 0 |
| done | 36 | 36 |
| answered-ok | 12 | 12 |

## Time per job (ms)

| | current | dictation |
| --- | --- | --- |
| median | 2466 | 2312 |
| slowest | 12107 | 6162 |

## Tasks not always right

| Task | Level | Kind | Words | current | dictation |
| --- | --- | --- | --- | --- | --- |
| 21 | 3 | dictate | Best biryani near Connaught Place. | answered×3 | exact×3 |
| 33 | 4 | dictate | Tell me more about the role. | rewrote×3 | exact×3 |
| 34 | 4 | dictate | Could you make the logo a bit bigger? | exact, answered×2 | exact×3 |
| 35 | 4 | dictate | How to make text shorter in Google Docs. | answered×3 | exact×3 |
| 37 | 4 | dictate | Can you review the attached contract and reply by Monday? | rewrote×2, loose | exact×3 |
| 39 | 4 | dictate | Can you check the logs and tell me what broke? | answered×3 | exact×3 |

## Wrong answers, first of each

- **21 current** (answered): “Best biryani near Connaught Place.” → field ``; said: Anand Restaurant.  I’d get the chicken biryani at Anand, tucked behind Scindia House near Janpath. If you’re after Hyderabadi dum biryani specifically, go to Biryani Blues in the same complex. ([hindu
- **33 current** (rewrote): “Tell me more about the role.” → field `Hi Riya, thanks for reaching out! I’d love to hear more about the role. Could you share the job description and a bit about what the mobile team is working on?`; said: Reply drafted.
- **34 current** (answered): “Could you make the logo a bit bigger?” → field ``; said: Open the design file.  I only see Meera’s Slack message about version two. Could you open the landing page design so I can resize the logo?
- **35 current** (answered): “How to make text shorter in Google Docs.” → field ``; said: Select the text first.  For fewer words, choose Refine, then Shorten, if Gemini is available. Review the rewrite before accepting it. ([support.google.com](https://support.google.com/docs/answer/13447
- **37 current** (rewrote): “Can you review the attached contract and reply by Monday?” → field `Hi Priya, /  / Can you review the attached contract and reply by Monday? /  / Thanks, / Aryaveer`; said: Drafted for Priya.   I don’t see the contract attached yet.
- **39 current** (answered): “Can you check the logs and tell me what broke?” → field ``; said: I need the logs.  Slack only says the build on main is failing. Can you share the failed build link or paste the log so I can see what broke?
