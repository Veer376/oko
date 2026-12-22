# Third-party notices

Oko itself is under the [GNU General Public License, version 3 only](LICENSE). The parts below were made by others and keep their own licences.

The full texts are in [Resources/Licenses](Resources/Licenses), one file for each part. A built Oko carries this page, the GPL and all these texts in `Oko.app/Contents/Resources`.

## In this repository

| Part | What Oko has of it | Licence | Text |
| --- | --- | --- | --- |
| [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit/tree/cd0b3e52d537db115ad3a9d89601f20e0bee8d27), © 2025 Kai Azim | A changed copy, in `Packages/DynamicNotchKit` | MIT | [DynamicNotchKit.txt](Resources/Licenses/DynamicNotchKit.txt) |
| [OpenAI Codex](https://github.com/openai/codex/tree/rust-v0.157.0) 0.157.0, © 2025 OpenAI | How a command is stopped, described and answered, rewritten in three Swift files. A few sentences in the `skill-creator` skill | Apache-2.0 | [Codex.txt](Resources/Licenses/Codex.txt), which names the files |
| [Geist and Geist Mono](https://github.com/vercel/geist-font), © 2026 The Geist Project Authors | The fonts, in `Packages/Island/Sources/IslandUI/Resources` | OFL-1.1 | [Geist.txt](Resources/Licenses/Geist.txt) |
| [Lucide](https://github.com/lucide-icons/lucide), © Lucide Contributors | 212 icons in the made-up screens of a benchmark, `docs/oko-harness/benchmark/screenshot-size/make/icons.json` | ISC | [lucide.txt](Resources/Licenses/lucide.txt) |
| [mlx-audio](https://github.com/Blaizzy/mlx-audio/tree/4510ba631faf5676b2bf4633161756664d154e28), © Prince Canuma and contributors | Three files, unchanged, kept with an old voice test in `evaluations/evidence/tts-mlx-2026-10-20`. The app does not use them | MIT | [mlx-audio-LICENSE.txt](evaluations/evidence/tts-mlx-2026-10-20/metadata/nano-mlx/mlx-audio-LICENSE.txt) |
| [Photo of Elon Musk](https://commons.wikimedia.org/wiki/File:Elon_Musk_Royal_Society.jpg), by Duncan Hull, 2018 | Shown small in one of the website's videos, `Website/media/tutorials/draw.mp4`, and in its still picture | CC-BY-SA-4.0 | [The licence](https://creativecommons.org/licenses/by-sa/4.0/legalcode) |

The same voice test has the model cards of two Kokoro versions (Apache-2.0) and of Chatterbox Nano (MIT).

Older versions in the git history have more: a changed copy of [Playwright](https://github.com/microsoft/playwright)'s browser extension in `browser-extension` (Apache-2.0, with its licence and notice beside it), and patches for [OpenSky](https://github.com/tanishqkancharla/opensky) and cua in `patches` (both MIT).

## Fetched by the build, and inside the built app

| Part | What it does | Version | Licence | Text |
| --- | --- | --- | --- | --- |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) by Fluid Inference | Runs the voice models | `16d0a174` | Apache-2.0 | [FluidAudio.txt](Resources/Licenses/FluidAudio.txt) |
| [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui), © 2020 Guillermo Gonzalez | Shows answers as formatted text | 2.4.1 | MIT | [MarkdownUI.txt](Resources/Licenses/MarkdownUI.txt) |
| [NetworkImage](https://github.com/gonzalezreal/NetworkImage), © 2020 Guille Gonzalez | Pictures in that text | 6.0.1 | MIT | [NetworkImage.txt](Resources/Licenses/NetworkImage.txt) |
| [swift-cmark](https://github.com/swiftlang/swift-cmark), © 2014 John MacFarlane | Reads Markdown | 0.9.0 | BSD-2-Clause | [swift-cmark.txt](Resources/Licenses/swift-cmark.txt) |
| [SwiftMath](https://github.com/mgriebling/SwiftMath), © 2023 Computer Inspirations, from iosMath, © 2013 MathChat | Equations in that text | 1.7.3 | MIT | [SwiftMath.txt](Resources/Licenses/SwiftMath.txt) |
| [mermaid](https://github.com/mermaid-js/mermaid), © 2014 – 2022 Knut Sveidqvist | Diagrams on a canvas | 11.4.1 | MIT | [mermaid.txt](Resources/Licenses/mermaid.txt) |
| [marked](https://github.com/markedjs/marked), © MarkedJS and Christopher Jeffrey | Markdown on a canvas | 12.0.2 | MIT | [marked.txt](Resources/Licenses/marked.txt) |
| [KaTeX](https://github.com/KaTeX/KaTeX), © 2013 – 2020 Khan Academy and others | Equations on a canvas | 0.16.11 | MIT | [KaTeX.txt](Resources/Licenses/KaTeX.txt) |
| [Lucide](https://github.com/lucide-icons/lucide), © Lucide Contributors | Icons on a canvas | 0.460.0 | ISC | [lucide.txt](Resources/Licenses/lucide.txt) |
| [cua-driver](https://github.com/Veer376/cua/tree/15f6e4a68cf2e18359d2070d40ee6acd32e39536), © 2025 Cua AI, Inc., from a fork of [trycua/cua](https://github.com/trycua/cua) | Clicks and types in other apps | 0.38.0 | MIT | [cua-driver.txt](Resources/Licenses/cua-driver.txt) |

Most of them contain work of others again. The same files have those texts too:

- **FluidAudio:** [text-processing-rs](https://github.com/FluidInference/text-processing-rs) 0.3.1, which turns numbers and dates into words (Apache-2.0), with rules from NVIDIA's NeMo Text Processing (Apache-2.0) and the Rust packages it is built from (MIT or Apache-2.0). Then parts that Oko does not use: [fastcluster](https://github.com/fastcluster/fastcluster) (BSD-2-Clause), a rewrite of [VBx](https://github.com/BUTSpeechFIT/VBx) (Apache-2.0), and code, dictionaries and word lists for other voices and languages (Apache-2.0, MIT, BSD-3-Clause and [the GPL](#word-lists-under-the-gpl)).
- **swift-cmark:** small parts of houdini, utf8proc and GitHub's Markdown code (MIT).
- **SwiftMath:** twelve maths fonts. Asana Math, Euler Math, Fira Math, Garamond-Math, KpMath Light, KpMath Sans, Lete Sans Math, Libertinus Math, Noto Sans Math and XITS Math are under OFL-1.1, Latin Modern Math and TeX Gyre Termes Math under the GUST Font License.
- **mermaid:** the npm packages it is built from (MIT, ISC, BSD-3-Clause and Apache-2.0).
- **marked:** parts of John Gruber's Markdown (BSD-3-Clause).
- **KaTeX:** its fonts (OFL-1.1).
- **Lucide:** icons from Feather, © Cole Bemis (MIT).
- **cua-driver:** code from yabai, T3 Code and others (MIT), and [Rust packages](#packages-inside-the-driver). Its source also describes an add-on with a model under the AGPL. Oko does not build or install that.

## Downloaded by the app at the first start

| Part | What it does | Licence | Text |
| --- | --- | --- | --- |
| [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by Moondream, based on [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA, [converted to Core ML](https://huggingface.co/FluidInference/parakeet-ultra-coreml) by Fluid Inference | Speech to text | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/legalcode) | [Parakeet-Ultra.txt](Resources/Licenses/Parakeet-Ultra.txt) |
| [Phonon 31M English](https://huggingface.co/gradium/phonon-31m-en) by Gradium, [converted to Core ML](https://huggingface.co/FluidInference/pocket-tts-coreml) by Fluid Inference | Oko's voice | Apache-2.0 | [Phonon.txt](Resources/Licenses/Phonon.txt) |

Oko uses both models as they are. [VoiceModels.json](Resources/VoiceModels.json) names the exact version and the hash of every file.

## Word lists under the GPL

FluidAudio contains word lists for LuxTTS, a voice that Oko does not use. The build copies them into the two voice helpers, as `FluidAudio_LuxTtsG2pResources.bundle`. They come from three sources:

- [espeak-ng](https://github.com/espeak-ng/espeak-ng), GPL-3.0-or-later
- [FrequencyWords](https://github.com/hermitdave/FrequencyWords), CC-BY-SA-4.0
- [english-words](https://github.com/dwyl/english-words), Unlicense

FluidAudio says that an app without LuxTTS can leave them out. Nobody has tried that with Oko yet.

## Packages inside the driver

Most are MIT, or let you choose MIT, which Oko does. The others:

| Licence | Packages |
| --- | --- |
| Unicode-3.0 | the ICU4X family (`icu_*`, `zerovec`, `yoke` and others); also `unicode-ident` (with MIT or Apache-2.0) |
| Apache-2.0 | `ciborium`, `ciborium-io`, `ciborium-ll`, `coset`, `unicode-general-category`; also `ring` (with ISC), `regorus` (with MIT and BSD-3-Clause) and `ryu` (or BSL-1.0) |
| MPL-2.0 | the `uniffi` family, unchanged. Its source is at [mozilla/uniffi-rs](https://github.com/mozilla/uniffi-rs/tree/v0.31.0) |
| BSD-3-Clause | `subtle`, `tiny-skia`, `tiny-skia-path`; also `moxcms` and `pxfm` (or Apache-2.0) |
| BSD-2-Clause | `arrayref` |
| ISC | `rustls-webpki`, `untrusted` |
| Zlib | `foldhash` |
| MIT-0 | `borrow-or-share` |
| CDLA-Permissive-2.0 | `webpki-roots` |

## Used only while developing

The website is built with Vite. The [log viewer](DeveloperTools/DiagnosticsViewer/README.md) uses React, Lucide, TypeScript and Vite. The pages in [Design](Design/README.md) load the Geist fonts from Google and the canvas libraries from jsDelivr. None of them is part of the app.

Oko's icon, its other skills and its sounds, which [a script](scripts/generate-sound-cues.py) writes, were made for Oko. An image model drew the coast in `Design/cursor/coast.jpg`.

## When a version changes

After `scripts/setup.sh`, run `node scripts/collect-licenses.mjs`. It writes the texts again. Then put the new version into this page. A [test](Tests/Setup/test_notices.py) fails while either of them still names the old one.
