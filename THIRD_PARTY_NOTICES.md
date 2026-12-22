# Third-party notices

Oko is built with the parts below. They belong to their authors and keep their own licences. Oko's own code has no licence yet.

<!-- BEFORE PUBLISHING: when the licence is chosen, name it in the sentence above. -->

## In this repository

| Part | Where | Licence |
| --- | --- | --- |
| [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit/tree/cd0b3e52d537db115ad3a9d89601f20e0bee8d27), © 2025 Kai Azim, changed for Oko | `Packages/DynamicNotchKit` | [MIT](Packages/DynamicNotchKit/LICENSE) |
| [OpenAI Codex](https://github.com/openai/codex/tree/rust-v0.157.0), © 2025 OpenAI: how a command is stopped, described and answered, rewritten in Swift | three files, named in the [notice](Resources/HarnessSandboxLicenses/NOTICE.txt) | [Apache-2.0](Resources/HarnessSandboxLicenses/Codex.txt) |
| [Geist and Geist Mono](https://github.com/vercel/geist-font), © 2026 The Geist Project Authors | `Packages/Island/Sources/IslandUI/Resources` | [OFL-1.1](Packages/Island/Sources/IslandUI/Resources/Geist-OFL.txt) |

## Fetched by the build, and inside the built app

| Part | What it does | Version | Licence |
| --- | --- | --- | --- |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) by Fluid Inference | Runs the voice models | `16d0a174` | [Apache-2.0](Resources/VoiceLicenses/FluidAudio.txt) |
| inside it: [text-processing-rs](https://github.com/FluidInference/text-processing-rs) by Fluid Inference | Turns numbers and dates into words | 0.3.1 | Apache-2.0 |
| inside it: [fastcluster](https://github.com/fastcluster/fastcluster), © Daniel Müllner and Google | Not used by Oko | | BSD-2-Clause |
| inside it: a rewrite of [VBx](https://github.com/BUTSpeechFIT/VBx) by BUT Speech@FIT | Not used by Oko | | Apache-2.0 |
| inside it: word lists for another voice | Not used by Oko | | [see below](#word-lists-under-the-gpl) |
| [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui), © 2020 Guillermo Gonzalez | Shows answers as formatted text | 2.4.1 | MIT |
| [NetworkImage](https://github.com/gonzalezreal/NetworkImage), © 2020 Guille Gonzalez | Pictures in that text | 6.0.1 | MIT |
| [swift-cmark](https://github.com/swiftlang/swift-cmark), © 2014 John MacFarlane | Reads Markdown | 0.9.0 | BSD-2-Clause, small parts MIT and CC-BY-SA-4.0 |
| [SwiftMath](https://github.com/mgriebling/SwiftMath), © 2023 Computer Inspirations, from iosMath by MathChat | Equations in that text | 1.7.3 | MIT |
| inside it: twelve math fonts | | | OFL-1.1; Latin Modern and TeX Gyre Termes under the GUST Font License |
| [mermaid](https://github.com/mermaid-js/mermaid), © 2014 – 2022 Knut Sveidqvist | Diagrams on a canvas | 11.4.1 | MIT |
| [marked](https://github.com/markedjs/marked), © MarkedJS and Christopher Jeffrey | Markdown on a canvas | 12.0.2 | MIT |
| [KaTeX](https://github.com/KaTeX/KaTeX), © 2013 – 2020 Khan Academy and others | Equations on a canvas | 0.16.11 | MIT, its fonts OFL-1.1 |
| [Lucide](https://github.com/lucide-icons/lucide), © Lucide Contributors, parts © Cole Bemis (Feather) | Icons on a canvas | 0.460.0 | ISC, parts MIT |
| [cua-driver](https://github.com/Veer376/cua/tree/15f6e4a68cf2e18359d2070d40ee6acd32e39536), © 2025 Cua AI, Inc., from a fork of [trycua/cua](https://github.com/trycua/cua) | Clicks and types in other apps | 0.38.0 | MIT |
| inside it: 315 Rust packages | | [Cargo.lock](https://github.com/Veer376/cua/blob/15f6e4a68cf2e18359d2070d40ee6acd32e39536/libs/cua-driver/rust/Cargo.lock) | [see below](#packages-inside-the-driver) |

## Downloaded by the app at the first start

| Part | What it does | Licence |
| --- | --- | --- |
| [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by Moondream, based on [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA, [converted to Core ML](https://huggingface.co/FluidInference/parakeet-ultra-coreml) by Fluid Inference | Speech to text | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/legalcode) |
| [Phonon 31M English](https://huggingface.co/gradium/phonon-31m-en) by Gradium, [converted to Core ML](https://huggingface.co/FluidInference/pocket-tts-coreml) by Fluid Inference | Oko's voice | [Apache-2.0](Resources/VoiceLicenses/Phonon.txt) |

Oko uses both models as they are. [VoiceModels.json](Resources/VoiceModels.json) names the exact version and the hash of every file.

## Word lists under the GPL

FluidAudio contains files for LuxTTS, a voice that Oko does not use. They come from three sources:

- [espeak-ng](https://github.com/espeak-ng/espeak-ng), GPL-3.0-or-later
- [FrequencyWords](https://github.com/hermitdave/FrequencyWords), CC-BY-SA-4.0
- [english-words](https://github.com/dwyl/english-words), Unlicense

They are not in this repository. The build copies them into the two voice helpers, as `FluidAudio_LuxTtsG2pResources.bundle`, so a built Oko contains them. Whoever gives a built app to others has to follow the GPL for them, or leave them out. FluidAudio says that an app without LuxTTS can do that. Nobody has tried it with Oko yet.

## Packages inside the driver

271 of the 315 are MIT, or let you choose MIT. The others:

| Licence | Packages |
| --- | --- |
| Unicode-3.0 | the ICU4X family (`icu_*`, `zerovec`, `yoke` and others); also `unicode-ident` (with MIT or Apache-2.0) |
| Apache-2.0 | `ciborium`, `ciborium-io`, `ciborium-ll`, `coset`, `unicode-general-category`; also `ring` (with ISC), `regorus` (with MIT and BSD-3-Clause) and `ryu` (or BSL-1.0) |
| MPL-2.0 | the `uniffi` family |
| BSD-3-Clause | `subtle`, `tiny-skia`, `tiny-skia-path`; also `moxcms` and `pxfm` (or Apache-2.0) |
| BSD-2-Clause | `arrayref` |
| ISC | `rustls-webpki`, `untrusted` |
| Zlib | `foldhash` |
| MIT-0 | `borrow-or-share` |
| CDLA-Permissive-2.0 | `webpki-roots` |

This prints the whole list, after `scripts/setup.sh`. Nine more lines are parts of the driver itself.

```bash
CARGO_HOME=$PWD/ComputerUse/tools/cargo RUSTUP_HOME=$PWD/ComputerUse/tools/rustup ComputerUse/tools/cargo/bin/cargo tree --manifest-path ComputerUse/vendor/veer376-cua/libs/cua-driver/rust/Cargo.toml -p cua-driver -e normal --prefix none -f '{p} {l}' | sed 's/ (\*)$//' | sort -u
```

## Used only while developing

The website is built with Vite. The [log viewer](DeveloperTools/DiagnosticsViewer/README.md) uses React, Lucide, TypeScript and Vite. The pages in [Design](Design/README.md) load the Geist fonts from Google and the canvas libraries from jsDelivr. None of them is part of the app.

Oko's sounds, its icon and its built-in skills were made for Oko.
