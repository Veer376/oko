# Measured evidence: which output format an LLM writes most reliably and cheaply (as of 2 December 2026)

Reading notes for the report writer:

- Every row gives source, date, models, task and result. "Vendor" means the party selling or maintaining the format ran the test. "Independent" means a third party did.
- Page contents were read through a fetch tool that summarises pages. Where a number was derived by that summary step rather than quoted from a table, it is flagged "derived".
- Model generations matter. Results on 2024 models (GPT-4o, Claude 3.5, Llama 3) are marked as such, because several effects shrink or vanish on 2025-2026 models.

## 1. Papers on LLM-generated interfaces: what format did the model write, how was it judged, what won?

### Takeaway
In both headline papers the model writes a complete HTML/CSS/JS page, not a declarative schema, and human raters prefer the result to markdown or chat text by wide margins (83% vs 14% at Google; 84% vs 12% at Stanford against the same model's chat answer). Neither paper compares HTML against a constrained UI format, and neither reports token cost; both report generation times of a minute or more.

### Cited Findings

**Google, "Generative UI: LLMs are Effective UI Generators" (arXiv 2604.09577, submitted 24 Feb 2026; Leviathan et al.)**
- Output format: one fully generated web page in HTML, CSS and JavaScript styled with Tailwind, plus tool endpoints for image generation, image retrieval and search. System instructions are about 3,000 words. Nine post-processors repair the output (JavaScript parse errors, missing Tailwind directives, attribute escaping, hallucinated assets and others). — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- Judging: pairwise human preference, 3-point scale, 2 raters per item, latency hidden (results pre-cached). 100 LMArena prompts (8 removed) plus 100 hand-picked information-seeking prompts. Rater count and significance tests are not reported. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- ELO, LMArena prompts: human-expert website 1800.3; Generative UI 1736.2; generated markdown 1437.7; top search result 1352.2; generated plain text 1173.7. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- ELO, information-seeking prompts: human expert 1821.5; Generative UI 1727.3; top search result 1424.3; markdown 1385.5; text 1141.4. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- Pairwise win rates, LMArena: Generative UI beat markdown 82.8% to 13.9%, beat the top search result 90% to 6.7%, beat text 97.0% to 3.0%, and lost to human experts 35.3% to 50.0%. Information-seeking: 90.5% to 6.5% against markdown; 30.0% to 55.5% against experts. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- Output errors by model generation, LMArena prompts: Gemini 3 0%, Gemini 2.5 Pro 0%, Gemini 2.5 Flash 0%, Gemini 2.0 Flash 29%, Gemini 2.0 Flash-Lite 60%. ELO in the same ablation: 1706.7, 1653.6, 1623.9, 1332.9, 1183.0. On information-seeking prompts errors were 0% for all but Flash-Lite (1%). "Output error" is not defined in the paper. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- Prompt ablation (ELO, separate scale): full prompt 1553.23; minimal prompt (only tool instructions and "valid HTML") 1496.00; philosophy section removed 1450.77. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- Speed: generation "can often take a minute or two"; streaming a partially rendered page roughly halves perceived wait. No per-model timings. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- Expert baseline (PAGEN): Upwork freelancers paid $100-$130 per site, about 3-5 hours each; 18 of 34 contacted contractors took part. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)

**Stanford SALT, "Generative Interfaces for Language Models" (arXiv 2508.19227, v2 dated 7 Oct 2025; Findings of ACL 2026; Chen, Zhang, Zhang, Shao, Yang)**
- Output format: executable HTML/CSS/JS. Before writing code the model produces an intermediate structured representation (an interaction-flow graph plus per-component finite state machines), then iterates: candidates are scored by an LLM-written rubric, stopping at a score of 90 or after 5 rounds. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2); venue per [ACL Anthology](https://aclanthology.org/2026.findings-acl.74/)
- Models: Claude 3.7 as the generator and as one baseline; GPT-4o as a chat baseline; Gemini 2.5 Flash for the real-user study. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- Judging: 100 queries across 10 domains; pairwise on Prolific; 3 annotators per item, majority vote; Fleiss' kappa 0.525. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- Overall human preference: generated UI beat Claude 3.7 chat 84% to 12% (4% tie); beat GPT-4o chat 69% to 30%; beat the naive "solve it with UI" prompt on the same model 75% to 17%. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- By domain: 93.8% preference in data analysis and visualisation, 87.5% in business strategy, 50.0% in advanced AI/ML topics. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- Ablation (share of comparisons the full system won): against a natural-language intermediate representation, one-shot: 82% to 13%; against structured representation, one-shot: 78% to 17%; against structured plus iterative but with a fixed rubric: 54% to 31%. Iteration is worth +14 points; structured over natural-language planning is worth +4 points. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- Real-user study: 76 participants, 380 self-written queries, interfaces generated by Gemini 2.5 Flash: 50.8% win, 8.2% tie, 41.1% loss. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- LLM-judge agreement with human pairwise judgments: 69.0%; the authors note a length bias. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- Cost and failure: iterative refinement takes "up to several minutes". Token cost, exact latency and failure rates are not reported. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)
- The abstract's "up to 72% improvement in human preference" is not derived in the text; the 84% vs 12% overall split against Claude 3.7 chat is the nearest table figure. — [arXiv 2508.19227](https://arxiv.org/html/2508.19227v2)

**2026 follow-ups that compare formats directly**
- "Shorter Is Not Cheaper" (arXiv 2610.32129, 23 Oct 2026; Jiantang Huang; independent, pre-registered). Task: 20 animated-explanation requests, each written either as free-form HTML/JS or as a declarative animation spec taught in context. Three Claude tiers, 60 jobs per cell; automated checkers, no human judging. Detailed numbers are under questions 3 and 4. Headline: HTML/JS was valid on the first attempt in 100% of jobs for all three Claude tiers, the spec in 85-95%. — [arXiv 2610.32129](https://arxiv.org/html/2610.32129v1)
- MDMA maintainers' benchmark of generative-UI formats (GitHub PR merged 27 Jul 2026; vendor-run, since MDMA is the maintainers' own format). 18 scenarios x 5 repeats x 5 formats x 3 models, 1,377 generations. Metric: share of scenarios where all 5 repeats passed the format's own validator. Results under question 4. — [MobileReality/mdma PR 62](https://github.com/MobileReality/mdma/pull/62)
- Google A2UI team (blog, 27 Oct 2026; vendor). Compared four ways for the model to write the same A2UI screen on a 51-task eval with gemini-3.5-flash: Direct JSON, "Express", "Atom" (S-expressions) and "Elemental" (HTML with custom elements). Per-format scores appear only in a chart image. The text says JSON trees under a complex schema are "slow and error-prone for LLMs" and that Express needs up to 3x fewer tokens. — [Google Developers Blog](https://developers.googleblog.com/fast-reliable-a2ui/)

### Inferences
- The two strongest human-preference results in the literature were both obtained with models writing raw HTML/CSS/JS. They show HTML is sufficient for high preference scores; they do not show it beats a constrained format, because none was tested.
- Google's error table is the clearest evidence that HTML reliability is a model-generation property: 29-60% errors on Gemini 2.0-class models, 0% on 2.5 and 3. Findings about HTML failure from 2024-era models should not be carried forward.
- Both systems lean on scaffolding around the model (nine post-processors at Google; up to five refinement rounds at Stanford). The preference numbers are for the system, not for a single raw generation. Stanford's one-shot variant lost 78% to 17% to the iterated one.
- Google's own format owner (A2UI) moved its default away from having the model write JSON directly in October 2026. That is a vendor decision, not a published measurement, but it points the same way as the independent evidence in question 4.

### Gaps
- No human-judged study was found that holds the model and prompts fixed and varies only the output format (HTML vs a declarative component format). The A2UI four-format eval is the closest and its numbers are in an image I could not read.
- The size of the PAGEN dataset is not stated in the paper.
- Neither headline paper reports output tokens or cost per interface.
- The SchemaGUI benchmark (arXiv 2608.22390) and AlignUI (arXiv 2601.17614) surfaced in search but were not read.

## 2. Does restricting output format hurt the model?

### Takeaway
On 2024 models it often did, by several points on reasoning tasks, but most of the loss came from the prompt and from schemas that forced the answer before the reasoning, not from constrained decoding itself. On 2025-2026 closed frontier models the measured penalty is near zero, provided the model can reason before it formats.

### Cited Findings

**Original claim**
- Tam et al., "Let Me Speak Freely?" (arXiv 2408.02442, Aug 2024; EMNLP 2024 industry track). Compared JSON mode, format-restricting instructions and "answer in prose then convert" on GSM8K, Last Letter and Shuffled Objects. Finding: stricter constraints gave lower reasoning accuracy, JSON mode usually worst. For GPT-3.5-Turbo in JSON mode the "answer" key came before "reason" in 100% of Last Letter responses, which removed chain-of-thought. On classification tasks JSON mode matched or beat free text. — [arXiv 2408.02442](https://arxiv.org/html/2408.02442v3); venue per [ACL Anthology](https://aclanthology.org/2024.emnlp-industry.91)
- Tam et al.'s reported figures for gpt-4o-mini (as tabulated by Castillo): GSM8K 94.57 free text vs 86.95 JSON mode vs 91.71 JSON schema; Last Letter 83.11 vs 76.00 vs 86.07; Shuffled Objects 82.85 vs 76.43 vs 81.77. — [Dylan Castillo](https://dylancastillo.co/posts/say-what-you-mean-sometimes.html)

**Rebuttal (vendor: dottxt sells structured-generation tooling)**
- Will Kurt, "Say What You Mean". Model: Llama-3-8B-Instruct. Unstructured vs structured accuracy: GSM8K 0.77 vs 0.78; Last Letter 0.73 vs 0.77; Shuffled Objects 0.41 vs 0.44. Criticisms: the two conditions used different prompts; the JSON prompt never described the schema; the paper's LLM-based answer parser scored 0.57 where a hand-written flexible regex scored 0.61 and a strict regex 0.35 on the same outputs. — [dottxt blog](https://blog.dottxt.ai/say-what-you-mean.html)

**Independent replication**
- Dylan Castillo (8 Dec 2024, updated 20 May 2025). Llama-3-8B: confirmed the rebuttal (Last Letter 74.00 free vs 78.00 structured; Shuffled Objects 42.68 vs 43.90; GSM8K 79.98 vs 79.45). gpt-4o-mini-2024-07-18, zero-shot: GSM8K 94.31 free vs 93.48 JSON schema; Last Letter 87.33 vs 90.00 (JSON mode); Shuffled Objects 95.12 vs 89.84 (JSON schema), 81.71 (JSON mode), 79.67 (function calling). Three-shot Shuffled Objects: 92.68 free vs 65.85 best structured, a 26.83-point gap. No significance tests. — [Dylan Castillo](https://dylancastillo.co/posts/say-what-you-mean-sometimes.html)

**2025-2026 follow-ups**
- JSONSchemaBench (arXiv 2501.10868, Jan-Feb 2025; ICML 2025; authors include the Guidance team). 10K real-world JSON schemas, six constrained-decoding frameworks. Reported: constrained decoding can speed generation by 50% over unconstrained, and improves downstream task accuracy by up to 4%, including on GSM8K. The best framework supports about twice as many real-world schemas as the worst. — [arXiv 2501.10868](https://arxiv.org/html/2501.10868v3)
- Causal-inference study (arXiv 2509.21791, revised Dec 2025). No causal effect of structured output format in 43 of 48 scenarios for GPT-4o; reasoning models such as o3 were more resilient than GPT-4o and GPT-4.1. — [arXiv 2509.21791](https://arxiv.org/html/2509.21791v3)
- "The Format Tax" (arXiv 2604.03616, 4 Apr 2026; Lee, D'Antoni, Berg-Kirkpatrick; independent). Six open-weight and four API models; JSON, XML, LaTeX, Markdown; GPQA, MATH-500, ZebraLogic, WritingBench.
  - Open-weight average change from free-form, prompt-only: qwen3-32b -5.8 points, qwen3-8b -6.6, olmo3-7b -3.5, smollm3-3b -3.4, nemotron3-nano -4.9, olmo3.1-32b -0.9 (derived averages from the paper's Table 3). — [arXiv 2604.03616](https://arxiv.org/html/2604.03616v1)
  - Source of the loss: the format-requesting prompt alone costs -3.9 points on average; grammar-constrained decoding adds a further -1.6. Of 39 significant cells, 36 appear under the prompt alone. Constrained decoding raised format validity from 55.7% to 92.2% without improving accuracy. — [arXiv 2604.03616](https://arxiv.org/html/2604.03616v1)
  - Recovery: answering free-form then reformatting in a second turn moved qwen3-32b from -6.7 to +1.3 and qwen3-8b from -8.0 to +2.3; it significantly improved 42 of 72 comparisons (average +6.8 points) at roughly double the tokens. Enabling thinking improved 43 of 72 (average +9.2 points). — [arXiv 2604.03616](https://arxiv.org/html/2604.03616v1)
  - Closed models, prompt-only average: claude-haiku-4.5 +1.2, grok-4.1-fast +2.5, gpt-5.4-nano +2.5, older gpt-5-nano -5.2. With constrained decoding gpt-5.4-nano fell to -15.9 on average, driven by non-JSON grammars (XML -59.4 points on ZebraLogic). — [arXiv 2604.03616](https://arxiv.org/html/2604.03616v1)
  - Markdown is one of the four "taxed" formats in this study: asking open-weight models for Markdown-structured answers cost qwen3-32b -4.6 and nemotron3-nano -4.8 points (derived). — [arXiv 2604.03616](https://arxiv.org/html/2604.03616v1)
- "Structure Tax" (AACL-IJCNLP 2026, Nov 2026; PayPal authors). Abstract-level finding only: reasoning-first field order matches or exceeds free-form accuracy; answer-first order causes steep drops, especially in smaller models. No numbers in the abstract. — [ACL Anthology](https://aclanthology.org/2026.aacl-long.209/)
- TOON vs JSON generation benchmark (arXiv 2603.03306, Feb 2026): constrained decoding cut Hermes-4-405B's one-shot accuracy from 92.5% (plain JSON) to 35.0%, while lifting Qwen2.5-Coder-7B from 0% to 75.0%. — [arXiv 2603.03306](https://arxiv.org/html/2603.03306)

### Inferences
- The 2024 "format restrictions hurt reasoning" result is best read as three separable effects: (a) the prompt asking for a format, (b) schemas that place the answer before the reasoning, (c) the decoder constraint. Measured sizes on open-weight models are roughly -4 points for (a) and -1.6 for (c); (b) is avoidable by design.
- For current closed frontier models there is no measured reasoning penalty for asking for a structured answer. The remaining risk is strict grammar enforcement on formats the provider's decoder handles poorly (the gpt-5.4-nano XML collapse).
- Thinking before formatting is the consistent remedy across studies. The catch, shown in question 3, is that an unfamiliar format makes the model think more, which costs tokens and time.
- Tool-call arguments are a form of format restriction. Castillo's function-calling condition was the weakest on Shuffled Objects for gpt-4o-mini (79.67 vs 95.12 free text), a 2024-model result with no significance test.

### Gaps
- No 2026 study was found that isolates tool calling (as opposed to JSON schema output) versus free text on frontier models.
- The Format Tax per-format averages are derived by the reading step from per-task tables; the report writer should treat them as approximate.
- JSONSchemaBench per-framework speed and quality tables were not read; only headline numbers are cited.
- The Structure Tax paper's numbers and model list are in the PDF, which was not read.

## 3. Token cost of the same content in different syntaxes, and whether writing the compact form stays accurate

### Takeaway
Compact notations do shorten the answer (25-67% fewer tokens is the measured range), but every independent test that also measured correctness found the saving partly or wholly cancelled: by repair loops, by extra reasoning tokens, or by lower validity. The vendor token claims are tokenizer counts of converted files, not measurements of a model writing each format.

### Cited Findings

**Vendor claims and how they were produced**
- Thesys OpenUI Lang (vendor). README table, tiktoken GPT-5 encoder, seven screens: OpenUI Lang 4,800 tokens total vs Vercel json-render 10,180 vs Thesys C1 JSON 9,948 (-52.8% and -51.7%). Per-screen range -45.4% (dashboard) to -67.1% (contact form). The "up to 67%" headline is the best single case. — [thesysdev/openui README](https://raw.githubusercontent.com/thesysdev/openui/main/README.md)
- Method behind that table: gpt-5.2 at temperature 0 wrote OpenUI Lang only, once per prompt; the parsed tree was then mechanically projected into YAML (9,122 tokens), json-render and C1 JSON. No model wrote the JSON formats, and no validity or accuracy was measured. Latency figures (4.9 s vs 14.2 s) assume a flat 60 tokens per second. — [thesysdev/openui benchmarks](https://github.com/thesysdev/openui/tree/main/benchmarks)
- Google A2UI (vendor, 27 Oct 2026): "Express" inference format needs up to 3x fewer tokens and up to 3x lower latency than Direct JSON for the same UI; gemini-3.5-flash; 51-task eval. Exact per-format figures are in a chart image only. — [Google Developers Blog](https://developers.googleblog.com/fast-reliable-a2ui/)
- Macaron-V1 technical report (vendor, arXiv 2608.09819, Aug 2026): on a 48-case internal gallery, raw HTML averaged about 1,224 output tokens against about 672 for its component-constrained TSX harness, a 45% reduction. Quality and render success for that comparison are not reported; the "up to 6x faster time-to-first-render" bundles a fine-tuned adapter, streaming and partial rendering. — [arXiv 2608.09819](https://arxiv.org/html/2608.09819v2)

**Independent measurements of writing the format**
- "Shorter Is Not Cheaper" (arXiv 2610.32129, 23 Oct 2026; pre-registered; three Claude tiers; 20 tasks x 3 repeats per cell). Declarative spec vs free-form HTML/JS, medians: — [arXiv 2610.32129](https://arxiv.org/html/2610.32129v1)

  | Model | Format | Answer tokens | Reasoning tokens | Total output | Latency (s) | Cost incl. repair ($, per cell) |
  |---|---|---|---|---|---|---|
  | Opus | HTML/JS | 2,795 | 0 | 2,806 | 21.1 | 4.43 |
  | Opus | Spec | 2,043 | 402 | 2,472 | 20.7 | 4.63 |
  | Sonnet | HTML/JS | 2,558 | 0 | 2,595 | 13.6 | 2.13 |
  | Sonnet | Spec | 1,822 | 933 | 2,886 | 18.4 | 2.32 |
  | Haiku | HTML/JS | 2,926 | 2,454 | 5,538 | 21.6 | 0.20 |
  | Haiku | Spec | 1,706 | 4,710 | 6,504 | 28.0 | 0.30 |

  - Answer-token ratio spec/HTML: 0.70, 0.75, 0.60 (all significant). Total-output ratio: 0.81, 0.99, 1.13. Latency ratio: 0.90, 1.23, 1.25. No model was significantly faster with the spec; Sonnet and Haiku were slower.
  - The share of generations where the model chose to reason rose from 15% to 85% (Opus) and 20% to 88% (Sonnet) when writing the spec.
  - Time to first answer token was shorter for the spec on Opus (0.9 s vs 5.3 s) and Sonnet (0.9 s vs 9.3 s).
  - Open-weight follow-up, Qwen3-14B, thinking off: spec answers were 36% shorter and 35% faster (982 vs 1,618 tokens; 18.1 s vs 29.2 s) but passed all tests in 3% of jobs against 40% for HTML/JS.
- TOON vs JSON generation (arXiv 2603.03306, 8 Feb 2026; Ivan Matveev; 21 open-weight models via one API; 4 cases x 10 runs; up to 3 repair attempts). Total prompt+completion tokens and accuracy, averaged over models: — [arXiv 2603.03306](https://arxiv.org/html/2603.03306)

  | Case | JSON 1-shot / final / tokens | Constrained JSON | TOON |
  |---|---|---|---|
  | users (flat table) | 94.8% / 94.8% / 1,078 | 92.9% / 100% / 556 | 90.5% / 90.5% / 840 |
  | order (nested + array) | 81.9% / 81.9% / 1,746 | 78.6% / 83.3% / 1,255 | 74.3% / 78.6% / 1,585 |
  | company (deep hierarchy) | 18.6% / 43.8% / 3,575 | 21.9% / 48.1% / 2,592 | 0.0% / 48.6% / 2,567 |
  | invoice | 90.0% / 90.0% / 1,723 | 87.6% / 95.2% / 1,349 | 0.0% / 52.4% / 3,626 |

  - TOON saved 22% on the flat table but cost 2.1x JSON on the invoice case once repair loops were counted. On Qwen3-235B the TOON run used 4,715 tokens against 2,772 for JSON (+70%) because of the instructions needed to teach the format.
- "Notation Matters" (arXiv 2605.29676, v2 17 Jun 2026; Kutschka and Geiger; five open-weight configurations, 17B-32B class; four tool-use benchmarks, about 4,100 tasks). When only inputs were compressed, TOON cut tokens 2-18% per model. When the model also had to write tool calls in the compact format, token totals rose for some models (Qwen3-32B +8% to +11%), every configuration lost at least 4 points of accuracy, and BFCL accuracy fell from 82.7-93.3% (JSON) to 55.9-57.7% (TOON). Schemas compressed up to 23% and tool results up to 32%; tool calls showed no net saving. — [arXiv 2605.29676](https://arxiv.org/html/2605.29676)
- MDMA benchmark prompt-size observation (vendor of a competing format, Jul 2026): teaching A2UI in the prompt costs about 10.1k tokens with schema only and about 49.6k tokens with examples. — [MobileReality/mdma PR 62](https://github.com/MobileReality/mdma/pull/62)

### Inferences
- Two different quantities are routinely conflated: the length of the answer, and the cost of producing it. The answer does get shorter in a compact format. The cost includes the instructions needed to teach the format (input tokens every turn), extra reasoning the model spends on an unfamiliar syntax, and repairs. On reasoning-capable models the independent measurement is that total output moved between -19% and +13%, not -50%.
- The OpenUI "67% fewer tokens" figure is a true statement about string length under one tokenizer and says nothing about whether a model writes the format as reliably as JSON or HTML. It has not been independently verified as a generation result. The only third-party validity numbers for OpenUI Lang (MDMA's benchmark, question 4) range from 55.6% to 100% depending on the model.
- The one case where a compact format helps latency in the independent data is time to first answer token on Opus and Sonnet (under 1 s vs 5-9 s), because the model started writing sooner. That is a first-token effect, not a total-time effect, and it applied to models that chose not to think before writing HTML.
- With thinking disabled, a compact format is faster and shorter, and on a small open model it was almost never correct (3%). Whether a frontier model with thinking off keeps its validity in a taught format was not measured.
- Constrained decoding was the cheapest JSON condition in the Matveev data (556 vs 1,078 tokens on the flat case) because it removes retries and preamble. That is a saving a taught DSL cannot get unless the provider's grammar engine supports it.

### Gaps
- No independent benchmark was found that measures tokens and accuracy for a model writing the same UI in HTML, JSON, YAML, a JSX-like DSL and a line-oriented DSL under one harness on frontier models. The closest are 2610.32129 (one spec vs HTML, Claude only) and the MDMA PR (five declarative formats, no HTML arm, validity only).
- No measurement was found of YAML or XML as a written output format on 2026 models; Masciari et al. (2026) is cited by Kutschka and Geiger for this and was not read.
- The A2UI "up to 3x" figure has no published table or method.
- The TOON project's own README claim (76.4% accuracy vs JSON's 75.0% at about 40% fewer tokens across 4 models, a reading benchmark and not a writing one) appeared only in a search summary; the primary README was not opened, so it is not listed as a cited finding.
- Whether Thesys's `metrics.json` (measured time-to-first-token and tokens per second) has been published was not established.

## 4. What models are natively good at: familiar formats versus invented ones, and code inside JSON

### Takeaway
Formats abundant in training data (HTML, Markdown, plain JSON) are written at or near 100% validity by 2025-2026 frontier models; formats taught in the prompt run 5-15 points lower on first attempt for frontier models and collapse on small ones. Code wrapped in a JSON string measurably degraded 2024 models, and no rerun on current models was found.

### Cited Findings

**Familiar vs taught format, same task**
- arXiv 2610.32129 (Oct 2026, three Claude tiers), validity and all-tests-pass rates: — [arXiv 2610.32129](https://arxiv.org/html/2610.32129v1)

  | Model | Format | Valid 1st try | Valid after 1 repair | All tests pass 1st | All tests pass after repair |
  |---|---|---|---|---|---|
  | Opus | HTML/JS | 100 | 100 | 100 | 100 |
  | Opus | Spec | 88 | 100 | 83 | 95 |
  | Sonnet | HTML/JS | 100 | 100 | 95 | 95 |
  | Sonnet | Spec | 95 | 100 | 85 | 90 |
  | Haiku | HTML/JS | 100 | 100 | 93 | 93 |
  | Haiku | Spec | 85 | 97 | 72 | 83 |

  - After-repair differences (-5, -5, -10 points) were not statistically significant at 60 jobs per cell.
  - Qwen3-14B with thinking: HTML/JS valid after repair 95%, all tests pass 62%; spec valid 33%, all tests pass 17% (significant, p = 0.004). One mistake, an `=` prefix carried over from another syntax, accounted for 39 of 93 failing spec outputs.
  - Related work cited there: base 2B and 4B models produced valid A2UI for 3% and 62% of requests; a fine-tuned 4B model approached frontier quality.
- StructEval (arXiv 2505.20139, May 2025; TMLR Jan 2026; University of Waterloo; 2,035 examples, 18 formats, 12 models of the GPT-4o / Gemini 1.5-2.0 / Llama 3 generation). Composite scores: Text to HTML 92-99 for most models; Text to Markdown 87-99; JSON, CSV, YAML generation mostly above 90. Text to Mermaid 6-44 for all models (best 43.46, GPT-4.1-mini). Text to SVG best about 57 (GPT-4o 56.78). Text to Vega best about 65-72. Text to TOML 7-16 for open-source models against 75-91 for closed ones. Overall best average 76.02 (GPT-4o). Visual formats are scored 70% by a vision-model question-answering check, so the Mermaid and SVG scores mix syntax failure with visual-content failure. — [arXiv 2505.20139](https://arxiv.org/html/2505.20139v3)
- Google Generative UI: raw HTML/CSS/JS output errors 0% on Gemini 2.5 Flash, 2.5 Pro and 3; 29% and 60% on Gemini 2.0 Flash and Flash-Lite. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- MDMA benchmark (vendor-run, 27 Jul 2026), share of 18 scenarios where all 5 repeats passed the format's validator: — [MobileReality/mdma PR 62](https://github.com/MobileReality/mdma/pull/62)

  | Format | Opus 5 | GPT-5.6-terra | Gemma-4-26B |
  |---|---|---|---|
  | MDMA (Markdown-based, the maintainers' own) | 94.4% | 83.3% | 94.4% |
  | OpenUI Lang | 83.3% | 100% | 55.6% |
  | json-render | 83.3% | 72.2% | 38.9% |
  | A2UI protocol | 83.3% | 61.1% | 44.4% |
  | AGenUI (third-party A2UI SDK) | 38.9% | 72.2% | 77.8% |

  - AGenUI truncated 52.2% of Opus 5 generations at the 8k output ceiling, against 7.8% for A2UI. Validity means "the format's validator accepted it", not that the screen was correct or usable.
- TOON generation (21 open-weight models, Feb 2026): one-shot accuracy 0.0% on the deep-hierarchy and invoice cases against 18.6% and 90.0% for plain JSON; gemma-2-2b scored 0% on TOON across the board while reaching 100% final accuracy in JSON. — [arXiv 2603.03306](https://arxiv.org/html/2603.03306)

**Code inside JSON or function-call arguments**
- Aider, "LLMs are bad at returning code in JSON" (14 Aug 2024; independent). 133 Exercism Python exercises, 5 runs per model per strategy, one attempt each. Whole file in a Markdown fence vs the same file as a JSON string argument to a `write_file` function. — [Aider](https://aider.chat/2024/08/14/code-in-json.html)
  - Claude 3.5 Sonnet: 60.5% Markdown vs 54.1% JSON. DeepSeek Coder V2 0724: 60.6% vs 51.1%. — figures as quoted in the search summary of [Simon Willison's write-up](https://simonwillison.net/2024/Aug/16/llms-are-bad-at-returning-code-in-json)
  - gpt-4o-2024-05-13 lost 0.4 points (within noise). gpt-4o-2024-08-06 with `strict=True` did no better than non-strict JSON, and both were well below Markdown. — [Aider](https://aider.chat/2024/08/14/code-in-json.html)
  - The JSON itself was reliably valid; the damage was to the code inside it (syntax and indentation errors from quote escaping). Claude 3.5 Sonnet made no syntax errors in either format and still scored 6.4 points lower in JSON, which the author reads as the wrapping costing attention rather than only causing escaping bugs. — [Aider](https://aider.chat/2024/08/14/code-in-json.html)
- Aider's earlier unified-diff post reports the same failure on GPT-4 Turbo: code is often syntactically incorrect when unpacked from JSON, or the JSON fails to decode. — [Aider](https://aider.chat/docs/unified-diffs.html)
- Anthropic's streaming documentation (current, Dec 2026) states that with unbuffered tool-argument streaming the client "might receive partial or invalid JSON" and must guard the parse. No rate is given. — [Claude API docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/fine-grained-tool-streaming)

### Inferences
- The in-distribution advantage is real but its size depends on model tier. On frontier models it is a first-attempt gap of 5-15 points that one repair round mostly closes. On small or older models it is the difference between working and not working. A product running one frontier model with a repair path is in the first regime.
- "Familiar" has to be judged per format, not per family. HTML and Markdown are near-solved; Mermaid and SVG, also common on the web, scored far lower on 2024-2025 models. Part of that is the visual-correctness scoring, so the StructEval gap overstates pure syntax failure, but it argues against assuming every web-native format is safe.
- The MDMA result that a Markdown-based format scored highest on two of three models is consistent with the in-distribution argument, and is also the maintainers' own format tested with their own validator. It should be cited as vendor evidence.
- The Aider result is the only controlled measurement of code-in-JSON degradation and it is from August 2024 (Claude 3.5 Sonnet, GPT-4o). The mechanism (escaping newlines and quotes inside a string) still applies to any HTML or script passed as a tool-call argument, but the current size of the effect is unmeasured.
- Errors in a taught format cluster on a few recurring mistakes carried over from neighbouring syntaxes (the `=` prefix; dynamic-key indexing). A tolerant parser that accepts the common near-misses would likely recover a large share of first-attempt failures; this is an inference from the error distribution, not a tested result.

### Gaps
- No 2025-2026 rerun of the code-in-JSON experiment on current frontier models was found.
- StructEval tested no model newer than GPT-4.1-mini and o1-mini; Mermaid and SVG validity on 2026 frontier models is unmeasured in the sources read.
- No published measurement was found of escaping-error rates specifically for HTML carried in function-call arguments.
- The MDMA full report (output tokens, per-scenario detail) was not retrieved.

## 5. Tool-call overhead: many small tool calls versus one inline text stream

### Takeaway
Vendor documentation gives fixed per-request token overheads and describes buffering behaviour, but no source was found that measures the latency or token cost of emitting an interface as many small tool calls against one streamed text block. The measured evidence is indirect.

### Cited Findings
- Anthropic (docs, current Dec 2026): supplying any tool adds a hidden tool-use system prompt. With `tool_choice` auto or none: 286 tokens on Opus 5.5, Opus 5, Sonnet 5.5 and Haiku 5.5; 354 on Sonnet 5; 290 on Opus 4.8; 675 on Opus 4.7; 496-497 on the 4.5/4.6 models; 313 on the 4.0/4.1 models. Forcing a tool (`any` or `tool`) raises it to 406 on Opus 5 and Haiku 5.5, 474 on Sonnet 5, 804 on Opus 4.7. Tool definitions, `tool_use` blocks and `tool_result` blocks are billed as ordinary tokens on top. — [Claude API docs, tool use pricing](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview)
- Anthropic (docs): by default the API buffers and validates each tool parameter value before streaming it, "so nothing prints for a large parameter until Claude has finished generating it". Setting `eager_input_streaming` removes the buffer, at the cost that the accumulated input "might not be valid JSON". No latency numbers are given. — [Claude API docs, fine-grained tool streaming](https://platform.claude.com/docs/en/agents-and-tools/tool-use/fine-grained-tool-streaming)
- Independent, open-weight models (Jun 2026): tool-call payloads are the one part of an agent transcript that did not get cheaper under compact notation; schemas compressed up to 23%, results up to 32%, tool calls showed no net saving. — [arXiv 2605.29676](https://arxiv.org/html/2605.29676)
- Independent, 2024 model: function calling was the weakest structured condition for gpt-4o-mini on a state-tracking task (79.67% vs 95.12% free text, zero-shot) and had high zero-shot parse-error rates that needed up to 3 retries. — [Dylan Castillo](https://dylancastillo.co/posts/say-what-you-mean-sometimes.html)
- Vendor (Google A2UI, Oct 2026): replacing model-written JSON with a small decision model answering about 30 layout questions per screen gave a component tree on screen in 92-298 ms and a complete screen in 0.8-1.7 s on 11 prompts, at 101-341 output tokens per screen. — [Google Developers Blog](https://developers.googleblog.com/fast-reliable-a2ui/)
- Practitioner blog (unverified method): a single small tool definition added about 401 input tokens to every call on one model. — [DEV Community](https://dev.to/synthorai/mcp-tool-overhead-measured-26-tools-003-every-call-4heh)
- End-to-end, not format-specific: a Jan 2026 benchmark reported tool-augmented GPT-4o configurations raising accuracy from 47.5% to 67.5% while latency went from about 8 s to about 317 s per example. — [arXiv 2601.02663](https://arxiv.org/abs/2601.02663v1)

### Inferences
- The fixed cost of having tools at all is small on current Claude models (286-474 input tokens per request) and cacheable; it is not the main cost.
- The structural cost of drawing through tool calls is that each call's arguments are JSON. That brings back the escaping problem from question 4 for any markup or code in the arguments, and by default delays the first visible fragment of a large argument until the whole value is generated. Unbuffered streaming removes the delay and hands validity checking to the client.
- If each small tool call requires a round trip (the model stops, the result returns, the model continues), every call adds a full request with its own time to first token and re-reads the context. Parallel tool calls in one response avoid the round trips but not the per-call JSON framing. This follows from how the APIs work; no source measured it for UI drawing.
- For a voice-turn path, the documented default buffering of tool arguments is the single most relevant vendor fact here: a long HTML string passed as one tool argument will not stream progressively unless eager input streaming is enabled.

### Gaps
- No measurement was found, from OpenAI, Anthropic, Google or an independent source, of latency or token overhead for N small tool calls versus one inline text stream carrying the same content.
- OpenAI's structured-output documentation (schema compilation latency on first use) and Google's function-calling documentation were not read; no figures from them are cited.
- The per-call output-token framing overhead of a `tool_use` block (name, id, JSON braces) is not published by Anthropic as a number.
- The JumpCloud "tool-calling latency vs text parsing" pages surfaced in search are vendor content without disclosed methodology and were not used.

## 6. Benchmarks and leaderboards for UI generation, and what they reveal about format

### Takeaway
The public UI leaderboards all have models write real front-end code (React/TypeScript/Tailwind or HTML) and rank by human pairwise votes. None varies the output format, so they show which model is best at writing web code, not which format is best.

### Cited Findings
- WebDev Arena (LMArena; launched Dec 2024; later folded into LMArena's Text Arena as a coding subset). Users compare two anonymous models' generated web apps and vote; ranking is Elo-like. The stack at launch was React, TypeScript and Tailwind; a later paper notes it covers only the Next.js framework. — [Simon Willison](https://simonwillison.net/2024/Dec/16/webdev-arena/); [LMArena blog](https://news.lmarena.ai/webdev-arena); [Epoch AI](https://epoch.ai/benchmarks/webdev-arena); framework limitation per [WebCoderBench, arXiv 2601.02430](https://arxiv.org/html/2601.02430v1)
- UI-Bench (arXiv 2508.20410, 28 Aug 2025; Jung, Garcinuno, Mateega). Compares 10 text-to-app tools on 30 prompts: 300 generated sites, 4,000+ expert pairwise judgments, TrueSkill-derived ranking with confidence intervals. It evaluates whole products, not models or formats. — [arXiv 2508.20410](https://arxiv.org/abs/2508.20410)
- Design Arena (YC company; public voting benchmark for AI design). Prompts are sorted into categories; newer app and game tracks let models edit files, run shell commands and deploy. — [Design Arena](https://designarena.ai/about)
- Google's paper uses LMArena prompts as its test set and places HTML-generating Gemini 3 at ELO 1736.2 against 1437.7 for the same model's markdown answer. — [arXiv 2604.09577](https://arxiv.org/html/2604.09577v1)
- StructEval is the only benchmark read that scores many output formats under one harness; it found HTML and Markdown near-solved and Mermaid, SVG, TikZ and Vega hard for 2024-2025 models. — [arXiv 2505.20139](https://arxiv.org/html/2505.20139v3)
- Vendor A2UI eval (51 tasks, four inference formats including one that is HTML with custom elements) exists but its scores are not published as text. — [Google Developers Blog](https://developers.googleblog.com/fast-reliable-a2ui/)

### Inferences
- That every public arena chose real web code as the thing models write is itself weak evidence of where models are strongest, and it means the yearly model improvements these leaderboards track accrue to HTML/React output and not to any private format.
- A team choosing a format cannot read the answer off a leaderboard. The decision needs its own fixed task set run in each candidate format on the model actually shipped, scored for first-attempt validity, total tokens including reasoning, time to first visible element and total time. The 2610.32129 design (pre-registered, paired tasks, validity before and after one repair) is a usable template.

### Gaps
- Current leaderboard standings were not retrieved; an aggregator page listed a leader and date that could not be verified against the primary leaderboard, so no ranking is cited.
- No leaderboard was found that reports output tokens or latency alongside preference.
- The list of the 10 tools in UI-Bench and their rankings is on the leaderboard site, which was not read.
- WebCoderBench (arXiv 2601.02430) and BigCodeArena (arXiv 2510.08697) surfaced in search and were not read.
