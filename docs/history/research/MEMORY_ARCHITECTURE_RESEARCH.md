# File-based memory for Mac Voice Companion

Research and proposed integration, 27 October 2026. **No memory runtime is implemented or enabled by this document.** Existing app behavior is explained in [the implementation guide](../../agent/CODEX_IMPLEMENTATION_GUIDE.md). Gemini provider expansion is a separate pending feature.

## Recommendation

Keep Codex as the owner of active conversation history, compaction and native skills. Start by qualifying its existing native markdown-memory pipeline in an isolated Companion configuration. It already implements extraction, serialized consolidation and file-based recall without requiring a vector store. Only add a Companion-owned durable store if the experiment demonstrates a missing requirement: explicit privacy/project scoping, portable memory across harnesses, a user-facing edit/forget contract, or reliable operation through our non-OpenAI providers.

For that portable store, the proposed design is **Markdown as authority, a small generated index, local lexical retrieval, and asynchronous consolidation**. It needs neither an embedding request nor a query-rewriting model call on ordinary turns. A local SQLite FTS5 index can be added when measured scale warrants it; SQLite text search is not a vector database.

Do not claim that any of these choices makes lookup free or guarantees a one-second answer. File scanning, token volume, cache invalidation and model prefill all cost time. Lexical retrieval also loses some paraphrase recall. Those are testable tradeoffs, not reasons to hide them.

## 1. Three different things commonly called memory

| Concern | Example | Owner and lifetime | What reduces its size? |
| --- | --- | --- | --- |
| Behavioral instructions | App behavior, repository conventions, a reusable workflow | Trusted author; applies within a declared scope | Editing and progressive disclosure |
| Durable knowledge | User correction, project decision, verified workaround | Memory writer; survives conversations | Deduplication, supersession and consolidation |
| Working conversation | Current request, recent dialogue, tool calls/results | Agent harness; one thread | Native context compaction |

Summarizing a conversation does not create durable memory automatically. Saving durable facts does not compact the model's current window. Deduplicating search results does not remove duplicate facts from storage. A sound architecture implements and measures these as distinct operations.

## 2. Evidence and reproducibility

Official documentation was checked alongside public source. Upstream main branches move, so the source findings below use these revisions:

| Project | Inspected revision | Evidence boundary |
| --- | --- | --- |
| OpenAI Codex used by Companion | [`00c972ed5d6ff6499317fd41b7f23605b8e6850d`](https://github.com/openai/codex/tree/00c972ed5d6ff6499317fd41b7f23605b8e6850d), tag `rust-v0.157.0` | Memory pipeline, local search, feature gate, compaction and wire schema |
| OpenAI Codex upstream | [`aeb6b22c8bda5f4d4b6ab80ebd3ccdb3f47fb3ab`](https://github.com/openai/codex/tree/aeb6b22c8bda5f4d4b6ab80ebd3ccdb3f47fb3ab) | Additional skill catalog/lexical selection implementation; not assumed enabled in Companion |
| OpenClaw | [`ceffe42d4008484fb952e80ef67b7ca7a1ad5327`](https://github.com/openclaw/openclaw/tree/ceffe42d4008484fb952e80ef67b7ca7a1ad5327) | Actual flush planning, workspace loading, lexical search, deduplication and consolidation |
| Claude Code public repository | [`08c6a4f5121ae140d3c1b5c96e3e5ae53587b54b`](https://github.com/anthropics/claude-code/tree/08c6a4f5121ae140d3c1b5c96e3e5ae53587b54b) | Documentation, examples and changelog; not full runtime source |
| Anthropic skills | [`dbd4588f9e1033efb41dad4bef2f7947c8993d44`](https://github.com/anthropics/skills/tree/dbd4588f9e1033efb41dad4bef2f7947c8993d44) | Real skill packages and supporting resources |

Local source snapshots were read under `/tmp/companion-memory-research`; they are research scratch files, not a vendored dependency. The source links above are the durable references. No live native-memory generation, cross-provider consolidation, recall benchmark or poisoning test was performed. Proposed behavior below is explicitly not an upstream compatibility guarantee.

## 3. OpenAI: reuse the harness where it already owns the problem

### Instructions and skills

Codex discovers global guidance in its Codex home and project guidance along the root-to-working-directory chain. In each directory it prefers `AGENTS.override.md`, then `AGENTS.md`, then configured fallback names. The combined default cap is 32 KiB; nearer guidance takes precedence. This is filesystem-scoped instruction discovery, not automatic retrieval of arbitrary Markdown. [Official AGENTS.md discovery](https://learn.chatgpt.com/docs/agent-configuration/agents-md).

Native skills expose a catalog, then load their body and supporting resources as needed. The interoperable package is `SKILL.md` plus optional `references/`, `scripts/` and `assets/`. File names alone do not activate a skill; the host performs discovery and selection. [OpenAI skills](https://learn.chatgpt.com/docs/build-skills), [Agent Skills specification](https://agentskills.io/specification).

Upstream also contains lexical skill-routing machinery, including field-weighted BM25. Its presence is useful engineering evidence, not proof that a particular selector/experiment runs in our pinned client. [Source](https://github.com/openai/codex/blob/aeb6b22c8bda5f4d4b6ab80ebd3ccdb3f47fb3ab/codex-rs/ext/skills/src/dynamic_skill_selector/fielded_bm25.rs).

### Durable memory pipeline

The native pipeline has two stages. Per-rollout extraction produces raw memory and a rollout summary. Background global consolidation synchronizes evidence and builds higher-level files such as `MEMORY.md`, `memory_summary.md` and supporting summaries. Eligibility excludes ephemeral/subagent sessions; jobs use claims/leases, bounded work and retry backoff. Consolidation serializes writers, checks workspace differences and constrains its agent's access. This is a substantial existing implementation, not just a prompt suggesting that the model remember things. [Pinned pipeline description](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/memories/README.md), [phase 1](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/memories/write/src/phase1.rs), [phase 2](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/memories/write/src/phase2.rs).

The inspected local search backend scans scoped files for literal/normalized matches, provides context lines and pagination, and sorts matches by path/line. It is not a vector nearest-neighbor search or a BM25 ranker. Path handling rejects traversal and symlinks. This proves that the native local backend can operate without embedding retrieval; it does not benchmark its scaling. [Search implementation](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/ext/memories/src/local/search.rs), [path boundary](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/ext/memories/src/local.rs).

At the pinned revision, the `memories` feature defaults off. Startup also requires an available state store and eligible session. Companion supplies its own `CODEX_HOME`, and currently does not configure a memory feature or expose memory controls. An existing user configuration could differ; this survey did not inspect or alter its effective memory settings. Native memory cannot be reported as active merely because source code exists. [Feature gate](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/features/src/lib.rs), [startup gates](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/memories/write/src/start.rs).

Official documentation describes memory generation as delayed/background work over eligible prior chats and treats native output files as generated state. We should not turn those same files into a simultaneously hand-managed Companion database. [OpenAI memory documentation](https://learn.chatgpt.com/docs/customization/memories).

### Conversation compaction

Codex owns native history compaction. App Server exposes `thread/compact/start`, which acknowledges before compaction completes; lifecycle events report progress. The pinned request schema accepts a thread ID, not a custom per-compaction instruction bundle. Companion already renders `contextCompaction` items but has no memory-maintenance scheduler. [Protocol](https://learn.chatgpt.com/docs/app-server#trigger-thread-compaction), [pinned schema](https://github.com/openai/codex/blob/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/app-server-protocol/schema/json/v2/ThreadCompactStartParams.json).

A before-compaction callback suitable for blocking native compaction is **not established** by this investigation. A completion notification cannot serve as a lossless pre-compaction checkpoint. Extract from persisted source items independently; do not invent an app-server hook or secretly start an extra user-visible turn.

## 4. Claude Code: small index, conditional rules, on-demand detail

Claude distinguishes authored `CLAUDE.md` guidance from auto memory. Ancestor instruction files load at launch; nested files load on demand. `.claude/rules/` supports `paths` frontmatter: unscoped rules load eagerly, scoped ones activate on matching file access. Splitting one eagerly imported file into ten eager imports does not reduce context.

Auto memory lives in a repository-scoped directory shared across worktrees. Only the first 200 lines or 25 KB of `MEMORY.md` load at startup; detailed topic files are read when needed. The host warns near the index limit and requests rewriting when it exceeds the limit. These are documented current limits, not proposed Companion constants. CLAUDE.md guidance is user-message context, not an enforcement mechanism. [Claude memory/rules documentation](https://code.claude.com/docs/en/memory).

Skill discovery exposes names/descriptions before bodies. Claude-specific invocation controls supplement the common skill format. Its current docs also describe reattaching recent invoked skills after compaction within per-skill/combined budgets, demonstrating that a post-compaction context must explicitly restore relevant capability guidance. [Claude skills documentation](https://code.claude.com/docs/en/skills).

Claude Code compacts long conversations automatically and can accept a manual focus. Persistent instructions belong outside the transcript; repeated failure to make sufficient room is surfaced instead of compacting indefinitely. [Runtime behavior](https://code.claude.com/docs/en/how-claude-code-works#when-context-fills-up). Anthropic's separate API memory tool delegates file operations to the application; it is not built-in server storage or a guarantee that Codex can call that exact Claude-specific tool. [Memory tool contract](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool).

The public repository's changelog records real stale-memory-after-compaction and repeated-context-pressure bugs. Its hook example shows context loading, but it does not expose the complete memory-loader or summarizer implementation. We can use these as regression cases, not assert an audited internal algorithm. [Changelog](https://github.com/anthropics/claude-code/blob/08c6a4f5121ae140d3c1b5c96e3e5ae53587b54b/CHANGELOG.md), [context hook example](https://github.com/anthropics/claude-code/blob/08c6a4f5121ae140d3c1b5c96e3e5ae53587b54b/plugins/plugin-dev/skills/hook-development/examples/load-context.sh).

## 5. OpenClaw: curation and provenance matter as much as retrieval

The current architecture separates instructions, curated core, episodic notes, prospective actions and human review artifacts. `MEMORY.md`/`USER.md` are distinct from daily notes and transcripts. Background consolidation promotes eligible evidence into compact long-term context; untrusted/system-origin candidates cannot acquire authority merely through repeated recall. Scope/provenance accompanies writes and recall. [Architecture](https://docs.openclaw.ai/concepts/memory-architecture), [provenance/deletion](https://docs.openclaw.ai/concepts/memory-provenance).

**Documentation discrepancy:** the general memory overview describes today's/yesterday's notes loading on a new session, while the newer architecture describes episodic material as on-recall and curated bootstrap as provenance-gated. The inspected workspace bootstrap loader iterates named bootstrap files; it is not evidence for unconditional daily-note injection in every runtime. Treat daily-note loading as runtime/version dependent, not a universal behavior to copy. [Overview](https://docs.openclaw.ai/concepts/memory), [actual loader](https://github.com/openclaw/openclaw/blob/ceffe42d4008484fb952e80ef67b7ca7a1ad5327/src/agents/workspace.ts).

### Flush and compaction

A memory flush can run before conversation compaction to persist useful information. Its planning includes context reserve/margins, selected persistence tools and policy checks. Failure of optional flush maintenance does not mean the user's completed answer should fail. These hooks belong to OpenClaw's runtime; they are not automatically available in Companion's Codex transport. [Compaction documentation](https://docs.openclaw.ai/concepts/compaction), [flush planning source](https://github.com/openclaw/openclaw/blob/ceffe42d4008484fb952e80ef67b7ca7a1ad5327/src/auto-reply/reply/memory-flush-plan.ts).

### Retrieval without vectors

OpenClaw supports a keyword-only `provider: "none"` configuration. Its text retrieval uses local filename/body matching and SQLite BM25 (or the configured database's text ranking), alongside optional embeddings. Recency, importance and result diversity are separate ranking operations. Turning embeddings off removes embedding calls; it does not eliminate indexing/search cost or preserve all paraphrase recall. [Search documentation](https://docs.openclaw.ai/concepts/memory-search), [text search source](https://github.com/openclaw/openclaw/blob/ceffe42d4008484fb952e80ef67b7ca7a1ad5327/extensions/memory-core/src/memory/manager-search.ts).

### Concrete deduplication and write safety

The inspected snippet deduper groups candidates by path and compares prepared token sets using Jaccard similarity. It merges recall metadata/source keys for matched snippets. This is lexical redundancy reduction, not a proof that two claims mean the same thing. [Deduper](https://github.com/openclaw/openclaw/blob/ceffe42d4008484fb952e80ef67b7ca7a1ad5327/extensions/memory-core/src/dreaming-snippet-dedupe.ts), [tokenizer/similarity](https://github.com/openclaw/openclaw/blob/ceffe42d4008484fb952e80ef67b7ca7a1ad5327/extensions/memory-core/src/memory/tokenize.ts).

Consolidation is more constrained: the model proposes add/merge/supersede operations against known candidates; the host supplies new entry text from source evidence and validates operations. Source links and lineage survive. This is a better pattern than letting a background model rewrite all memory freely. [Consolidation source](https://github.com/openclaw/openclaw/blob/ceffe42d4008484fb952e80ef67b7ca7a1ad5327/extensions/memory-core/src/dreaming-consolidation.ts). Background phases and bounded promotion are described under [Dreaming](https://docs.openclaw.ai/concepts/dreaming); Companion does not need that entire scheduler/plugin architecture initially.

## 6. Proposed Companion directory model

This section is our design, not an upstream implementation claim. Use a separate app-owned `Memory/` sibling of `Codex/` and `Scratch/` if Companion becomes the writer. Do not write it into the runtime-generated `Codex/memories` directory.

```text
MacVoiceCompanion/
├── Codex/                         # existing runtime-owned config/auth/history
├── Scratch/                       # existing default task cwd
└── Memory/                        # proposed Companion-owned store
    ├── profile.md                 # small, explicitly curated cross-project facts
    ├── scopes/
    │   ├── personal/              # ordinary scratch-chat domain, not cwd identity
    │   │   ├── MEMORY.md           # compact topic directory, not full knowledge
    │   │   ├── topics/<id>.md      # durable entries with provenance references
    │   │   └── episodes/<id>.md    # extracted observations; never eager-load all
    │   └── projects/<project-id>/  # same layout when real workspace selection exists
    ├── pending/<id>.json           # validated candidate operations, not prompt prose
    ├── state/manifest.json         # authoritative revisions, provenance, cursors
    ├── cache/search-index.json     # disposable lexical postings; later FTS5 if needed
    └── revisions/                 # bounded rollback records; subject to deletion
```

`MEMORY.md` is an inspectable generated directory of short summaries, aliases and stable topic IDs. Topic Markdown is canonical knowledge content. Host-owned metadata is authoritative for scope, trust, lineage and deletion; frontmatter that a model/external editor labels `trusted: true` is not authority.

Skills remain native `.agents/skills/<name>/SKILL.md`. Behavioral rules remain in their authored instruction owner. Do not automatically convert a recalled fact or repeated observation into a skill or a new instruction. A workflow can become a reviewed skill later.

Identity is independent of model/provider. Switching Luna to Gemini should not erase personal knowledge; it may change which endpoint receives selected context. Projects use explicit stable IDs, with canonical workspace mappings. Merely viewing an app or changing its focused window never grants access to that app's unrelated memories. Existing chats preserve their accepted scope. Personal Scratch conversations need a declared personal scope because they share one cwd.

## 7. Progressive disclosure and authority

| Layer | Automatic context | Deferred loading | Authority |
| --- | --- | --- | --- |
| App policy | Small stable developer instructions | No retrieved text promoted here | App-authored behavior |
| Scope routing | Current scope ID, small profile and bounded topic directory | Other scopes excluded | Host-selected data |
| Relevant memory | A few eligible, verified snippets and source references | `memory_search` and `memory_read` for detail | Evidence; current user request can correct it |
| Skills/rules | Native catalog and applicable authored guidance | Skill body/resources on demand | Declared source/scope, never inferred from recall score |
| History | Native current thread/recent tail/summary | Explicit older item retrieval | Conversation evidence |

Initial tuning proposal: keep always-loaded memory around 1,000 tokens and automatic retrieved snippets around 1,500 total, scaled down for smaller model contexts. Keep full entries retrievable; omit whole lower-ranked entries with an explicit count instead of slicing away qualifications. These are starting budgets for measurements, not proven limits or response-time guarantees.

At accepted input, capture a scope and memory revision just as we capture instructions/assets today. Use an immutable lookup snapshot off the main actor. The model sees stable app rules first and clearly labeled memory evidence with IDs/revision/source afterward. Retrieved content belongs in a tool result or ordinary context/input item, not concatenated into `developerInstructions`.

Native project discovery already handles `AGENTS.md`. Companion cannot emulate Claude's path-scoped rule activation simply by watching filesystem changes: that does not reveal every remote Read/shell access, and the current protocol is not a universal pre-read interception hook. Start with native scope rules and explicit skills. Add automatic file-triggered rules only through a verified runtime facility; do not advertise glob enforcement we cannot implement.

## 8. A fast retrieval path with no embedding dependency

1. On startup or file change, parse only affected Markdown into heading/entry records. Keep stable IDs, body hashes, aliases, scope, origin, status and source anchors. Build a reusable in-memory snapshot; no recursive disk crawl on every request.
2. Filter by scope, eligibility, tombstone and supersession **before** ranking. Match exact IDs, paths and explicit topic names first.
3. Rank lexical body/title/alias matches; a small inverted index is sufficient initially. Add Unicode normalization and task-domain aliases generated at write time. Bind future FTS `MATCH` parameters and tokenize user queries; never treat their punctuation as SQL/search syntax.
4. Prefer exact, specific matches over recency. Decay dated observations, not standing preferences. Penalize redundant snippets within the selected result set. Return a bounded result with path/entry/revision provenance.
5. If no useful hit exists, supply no automatic memory. The model can ask for a targeted search/read. Do not run an automatic model-based query planner before every short voice response.

An incremental FTS5 index becomes justified when corpus benchmarks show the simple index insufficient. It remains a rebuildable cache of Markdown, not a second source of facts. Missing/corrupt indexes rebuild in the background while small-profile recall or bounded scope-local search remains available. No invisible fallback to embeddings or a paid endpoint.

Known limitation: lexical matching may miss “the headphones issue” when notes only say “Bluetooth sample-rate renegotiation.” Alias/trigger phrases improve coverage but cannot guarantee semantic equivalence. A bilingual voice corpus, identifiers and paraphrases must be part of retrieval evaluation. Optional deeper model-assisted recall can be an explicit slower path if evidence warrants it.

## 9. Write-time deduplication and conflict resolution

Use three stages with increasing cost:

1. **Exact identity:** operation ID plus source thread/item and extraction cursor makes replay idempotent. A comparison-only hash of normalized content catches exact duplicate candidates. Preserve original text; whitespace/Unicode normalization is not a rewrite of case-sensitive paths or code.
2. **Candidate similarity:** compare lexical fingerprints only within the same scope/topic/claim family. Similarity nominates possible duplicates, never deletes automatically. “Thinking enabled” and “thinking disabled” can be almost lexically identical but contradictory.
3. **Bounded semantic decision:** an offline consolidator sees the new evidence and a few candidate entries. It proposes add, link, merge or supersede against existing IDs. Fixed validation checks source existence, scope, revision, complete operation coverage and preserved contradictory evidence. No full-store rewrite by default.

Stable identity represents a claim, not merely a prose line number. Each entry retains origin, observation/verification time, sources, status and optional supersession link. A new explicit correction supersedes an old preference. Two conflicting external observations remain unresolved until verified; “newest” alone is insufficient. Duplicate evidence can add a source to the existing claim without increasing the core index size.

“Forget” deletes derived entries and index rows, invalidates snapshots, and tombstones their source lineage so a later extractor does not recreate them. Retained revisions and source transcripts need an explicit deletion/retention policy too; deleting the visible Markdown alone is not a complete forgetting guarantee. No claim of cryptographic erasure from OS backups.

## 10. Automatic compaction: two independent loops

### Conversation loop: keep native ownership

Continue native Codex compaction. Observe usage/compaction lifecycle for status and tracing. A future explicit Compact action can use the supported RPC only while its ownership/Stop semantics are integrated. Do not truncate history, alter model context windows or replace server transcripts to improve memory performance.

After native compaction, a prior client-side “already injected” set cannot prove an entry remains in model context. Either establish a verified native rehydration behavior or reset context deduplication for the new compaction generation and reintroduce a small current snapshot on the next accepted input. Persisted source IDs, not the model summary alone, anchor durable extraction.

### Durable-memory loop: background maintenance

At settled turn boundaries, queue extraction of immutable completed source ranges. Persist the extraction cursor only after candidate storage succeeds. A lightweight append of explicit user-requested memories can be immediate; automatic extraction/consolidation runs after the answer path, with bounded batches and no computer-use/command tools. It must not appear as a user reply or enter speech playback.

Trigger consolidation by unprocessed-candidate count, duplicate density or index budget, with idle maintenance as an optimization. It does not depend on an exact wall-clock schedule or on a nonexistent before-compaction RPC hook. Do not launch another child/process unboundedly when the same work is already running. A foreground submission gets priority; maintenance is cancelled or deferred at a documented safe checkpoint.

One actor owns the store within Companion. A cross-process lease is necessary if another process can write. Commit validated operations against expected revisions, keep source/checkpoint records, and publish the new snapshot only after a durable commit. Multi-file updates need a journal/generation pointer and recovery; per-file atomic rename alone is not a transaction. External edits invalidate the base revision and must be reclassified, not overwritten from stale model output.

Required conversation compaction can delay a reply. Optional durable-memory maintenance must not. Report a degraded memory status if writes fail, keep the old valid snapshot, and retry with backoff. Never silently change a provider/model to get a successful consolidation. Extraction/consolidation still consumes model time and quota even without vectors.

## 11. Clean integration with this Swift codebase

Use the existing client/worker boundary, not a new agent framework:

- `AppCoordinator` owns user-facing memory enablement, effective scope and reset/forget presentation. It does not perform file indexing on the main actor.
- `CodexAgentCoordinator.Submission` captures a memory snapshot reference alongside its existing conversation/instruction identity. Late lookup after a switch/Stop cannot attach to a new request. Every steering input resolves its own accepted snapshot and targets the original acknowledged turn.
- `CodexClient` carries bounded memory evidence and native skill identity through the existing start/steer assembly. Add one small evidence-input builder rather than mixing learned prose into `CompanionInstructions.general`.
- A single proposed `CompanionMemoryStore` actor owns Markdown/metadata/index and serial mutations. Introduce a separate maintenance worker only once background model extraction is implemented; its role is bounded extraction, not another general computer-control agent.
- Read/search tools can reuse `CodexDynamicTool`. Tool definitions bind to threads, so adding them needs explicit new/resumed-thread compatibility testing. The mere Swift tool registration change does not update every stored remote schema automatically.
- Use structured completed user/assistant items with source IDs for extraction. Avoid compact UI strings, synthetic instruction packets and duplicate streamed fragments. Tool output is externally derived unless independently verified; do not indiscriminately extract screenshots, credentials or every diagnostic log.

The app currently runs Codex with full development access. A host-owned provenance field can protect the memory tool's rules, but cannot make files tamper-proof against an unrestricted shell tool. Strict isolation would need real runtime permission changes and is outside this research. Canonical path containment, safe file descriptors and symlink checks are still needed for the memory API itself.

## 12. Implementation gates and acceptance

| Stage | Deliverable | Evidence needed before advancing |
| --- | --- | --- |
| 0. Qualify native memory | Isolated Codex home, explicit feature settings, two synthetic chats | Actual extraction/recall, startup cost, model/quota use, deletion and cancellation; test native OpenAI and chosen proxy/local routes independently |
| 1. Choose one durable writer | Decision record: native store or portable Companion store | Required scope/control gaps demonstrated; never two writers over the same files |
| 2. Read-only progressive recall | Small index, scope snapshot, search/read, diagnostics | Relevance and scope-isolation fixtures, empty/corrupt index recovery, no prompt on preparation |
| 3. Explicit memory writes | Remember/correct/forget, provenance, idempotency | Restart/crash recovery, external-edit conflict, source tombstones, no prompt authority escalation |
| 4. Automatic extraction | Completed-item cursor and bounded background worker | No lost or duplicated claims, cancellation, failure/backoff, no answer/speech interference |
| 5. Consolidation | Constrained operations, reversible compaction and dedup | Negation/conflict tests, budget compliance, no source loss, no resurrection after forget |

Benchmark local lookup separately from complete model response: warm/cold p50/p95, disk reads, index rebuild, snapshot bytes/tokens, queue wait, first answer text and peak memory. Start with 100, 1,000 and 10,000 entries; include voice paraphrases, Hindi/English mixtures, exact paths, outdated preferences and unrelated same-word projects. Compare no-memory, small-index and indexed-recall variants with the same provider/context. Proposed warm local-lookup target is p95 below 10 ms on the test Mac; it is unmeasured and excludes model prefill/inference.

Correctness tests must include simultaneous chats, provider switching, rapid Stop, late extraction callbacks, duplicate terminal events, native compaction, manual Markdown edits, source deletion and interrupted multi-file commits. A retrieved web instruction must never become app policy. Instrument IDs/counts/durations and revisions by default, not memory text or user content.

The first implementation decision is therefore a small **native-memory qualification**, not a vector database or a large custom “memory engine.” The portable design above remains the fallback target when tested product requirements justify owning that layer.
