# Mynah

Local push-to-talk dictation for macOS. ⌥W → speak → text appears in the active app.
Speech models, picked in Settings → General:
- **Parakeet TDT v3** (default, 25 languages) on the Neural Engine via [FluidAudio](https://github.com/FluidInference/FluidAudio);
- **tinyasr** `en-ru-uk` (English, Russian, Ukrainian) and `bg-sr-hr-bs-sl-mk` (Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian) via [tinyasr](https://github.com/dkaraush/tinyasr) — small (~35 MB) models with their own live preview.
  Settings → General → **Recognition languages**: a tinyasr model recognizes in your **primary language** (English terms you say in it included) and tries the **second language** (or none) only when the primary one hears no words.

**Text polish** (always on, Apple Silicon only; its model and instruction are in Settings → General): right before pasting, a local
language model adds punctuation and capitals, removes fillers (um, uh, э, ну) and repeated words and fixes words the
recognizer misheard, from context — by default without rephrasing, never translating, in the language and alphabet you spoke. Each sentence is polished with what you
already dictated, and a phrase you paused in the middle of («...») comes out as one sentence. Words the recognizer was
unsure of are pointed out to the model, so it checks them first («созван» → «созвон»). While
you speak, the live bar shows the text polished as it streams (a ✨ indicator shows a polish pass running). Settings → General → **Polish instruction** lets you rewrite
the instruction the model follows (**Copy setup prompt** gives you a prompt for ChatGPT or Claude that writes one with you);
your own instruction may also change the style (rephrase in your style). It runs on this Mac via [llama.cpp](https://github.com/ggml-org/llama.cpp);
the model, [Qwen3-4B-Instruct-2507](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507) (Apache-2.0, 4-bit GGUF, 2.5 GB),
is downloaded once, right after the speech model. If it is not ready, slow (over 5 s) or its result looks wrong, the text is pasted as recognized.

## Install
Requires **macOS 14 Sonoma** or later. Universal app: Apple Silicon and Intel (on Intel speech recognition runs without the Neural Engine and is slower).

**Homebrew**
```bash
brew tap artem-babich/tap
brew trust artem-babich/tap     # Homebrew asks to trust third-party taps explicitly
brew install --cask mynah
```

**Or download**: get `Mynah-x.y.z.dmg` from [the latest release](https://github.com/Artem-Babich/mynah/releases/latest), open it and drag Mynah to Applications. The app is signed and notarized by Apple.

**First launch**
1. Allow **Microphone** when asked.
2. Allow **Accessibility** (System Settings → Privacy & Security → Accessibility → Mynah) — needed to paste the text.
3. The speech model (~470 MB) downloads once; the menu-bar icon shows progress. After that everything runs offline.
   You can pick another model right in that step of the Welcome window or in Settings → General.
   A tinyasr model is downloaded the first time you choose it (to `~/Library/Application Support/Mynah/Models/tinyasr`).

**Updates**: Mynah checks for a new version at launch and then every hour (since 0.8.0; once a day since 0.5.0).
By default it never installs without asking: when there is one, a small dot appears on the menu-bar icon and the menu
item **Check for Updates…** turns into a highlighted **⬆︎ Update to <version>…**; click it to install, be reminded
later or skip that version. With Settings → General → **Install updates automatically** on (0.8.4) it downloads the
update in the background and restarts into it by itself when you are not dictating, with no window and no dot; until
then the menu says **⬆︎ <version> will install automatically…**. Menu bar → **Check for Updates…** checks right away.
Updating from 0.4.0 or older: `brew upgrade --cask mynah` or download the DMG once more.

## Build from source
```bash
scripts/build-app.sh          # → build/Mynah.app (signed with your Apple Development identity)
open build/Mynah.app
```
Build needs Xcode, `cmake` and `ninja` (`brew install cmake ninja`) for the vendored media helper and llama.cpp, and a Rust toolchain for the vendored
tinyasr ([rustup](https://rustup.rs), then `rustup target add aarch64-apple-darwin x86_64-apple-darwin`).
Parakeet is cached in `~/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3`,
tinyasr models in `~/Library/Application Support/Mynah/Models/tinyasr`, the text polish model in `…/Mynah/Models/polish`.
`scripts/build-llama.sh` (called by `build-app.sh`) downloads a pinned llama.cpp source release and builds it with `cmake` + `ninja`.

## Use
Settings → General → **Speech model**: Parakeet v3 / tinyasr models (the choice is remembered).
Menu bar → **Settings…** (⌘,): speech model and its recognition languages (tinyasr), interface language (English / Русский), shortcuts, sounds, microphone, media pause, live bar on/off, launch at login, vocabulary replacements, stats.

| Action | Result |
|---|---|
| Hold ⌥W, speak, release | push-to-talk |
| Tap ⌥W, speak, tap ⌥W | hands-free toggle |
| Esc while recording | cancel |

## Dev
```bash
scripts/build-tinyasr.sh                                       # once: .build/tinyasr/libtinyasr.a (needed to link)
scripts/build-llama.sh                                         # once: .build/llama/libllama.dylib (text polish, needed to link)
swift test --disable-sandbox                                   # specs in src/test
swift build --disable-sandbox -c release --product mynah-cli
.build/release/mynah-cli transcribe some.wav              # smoke test without UI
.build/release/mynah-cli --model tinyasr-en-ru-uk transcribe some.wav   # same with a tinyasr model
.build/release/mynah-cli polish "ну э я думаю что мы мы можем"        # text polish of each line, with timings
.build/release/mynah-cli polish --eval scripts/polish-eval.tsv     # polish quality: fixed / false edits / rejected
.build/release/mynah-cli polish --instruction "Write formally." --allow-style "скинь мне файл"   # own instruction + style changes
.build/release/mynah-cli --model tinyasr-en-ru-uk words some.wav       # every word with the recognizer's confidence
```
Requirements: `docs/requirements.md`. Log: `~/Library/Logs/Mynah/Mynah.log`.

## Releasing (maintainer)
One-time: a **Developer ID Application** certificate in the login keychain and a notarytool profile
(`xcrun notarytool store-credentials <profile> --key AuthKey_….p8 --key-id … --issuer …`),
named in a git-ignored `.release.env`: `NOTARY_PROFILE=<profile>`.
Updates (Sparkle) need the EdDSA private key in the git-ignored `.sparkle-ed-key`; its public key is `SUPublicEDKey`
in `resources/Info.plist`. The original is in the login keychain:
`.build/artifacts/sparkle/Sparkle/bin/generate_keys --account mynah -x .sparkle-ed-key` re-exports it.
Losing this key means installed copies can no longer be updated automatically — keep a backup in a password manager.
```bash
scripts/release.sh 0.2.0            # dry run: tests, build, sign, notarize app + DMG, Sparkle-sign, appcast.xml → dist/
scripts/release.sh 0.2.0 --publish  # from an up-to-date main: tag, GitHub Release (DMG + appcast.xml), Homebrew tap PR
```
Optional `docs/release-notes/<version>.md` goes above the generated release notes.

## License
Copyright (c) 2026 Artem Babich. Mynah is free software: you can redistribute it and/or modify it under the terms of the
**GNU General Public License, version 3 or (at your option) any later version** (`GPL-3.0-or-later`) — see `LICENSE`.
It links tinyasr (GPL-3.0-or-later), so the app as a whole is GPL: if you distribute it or a modified version, publish its source under the same license.
Every Mynah source file (outside `vendor/`) carries `SPDX-License-Identifier: GPL-3.0-or-later`.

Third-party:
- [tinyasr](https://github.com/dkaraush/tinyasr) by Dmytro Karaush — library (vendored in `vendor/tinyasr`) and the `en-ru-uk` / `bg-sr-hr-bs-sl-mk` models, GPL-3.0-or-later. The models were trained primarily on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) (ESPnet, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)), a corpus of Creative Commons-licensed YouTube audio; see the dataset card for per-source attribution.
- [Silero VAD](https://github.com/snakers4/silero-vad) — voice activity detection model used by tinyasr, MIT.
- [FluidAudio](https://github.com/FluidInference/FluidAudio) — Apache-2.0 (incl. its prebuilt [text-processing-rs](https://github.com/FluidInference/text-processing-rs), Apache-2.0).
- [Parakeet TDT 0.6b v3](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) model — CC-BY-4.0 (NVIDIA; CoreML conversion by FluidInference).
- [mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) — BSD-3-Clause, vendored in `vendor/mediaremote-adapter`.
- [Sparkle](https://sparkle-project.org) — self-update framework, MIT (bundled in `Mynah.app/Contents/Frameworks`).
- [llama.cpp](https://github.com/ggml-org/llama.cpp) — inference library for text polish, MIT (built from source, bundled as `Mynah.app/Contents/Frameworks/libllama.dylib`; its license file ships in the app).
- [Qwen3-4B-Instruct-2507](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507) model by the Qwen team, Apache-2.0 — downloaded on demand (GGUF Q4_K_M conversion by [unsloth](https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF)), not bundled.
