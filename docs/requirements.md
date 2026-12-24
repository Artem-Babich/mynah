# Mynah — functional requirements

Personal local dictation app for macOS (superwhisper-style), built from scratch.

## Recognition
- R1. Speech is recognised fully on-device with the model chosen from a list (R47). The default is NVIDIA Parakeet TDT 0.6b v3 (multilingual, incl. Russian and English) via FluidAudio/CoreML; the alternatives are tinyasr models (R47–R51). No network after the chosen model's first download. (Rewritten 2026-12-06, was: Parakeet only.)
- R2. Model is the open CC-BY-4.0 conversion (`FluidInference/parakeet-tdt-0.6b-v3-coreml`). The Argmax Pro bundle shipped inside superwhisper must NOT be used (proprietary, NDA).
- R3. Language is auto-detected (no fixed language hint). For a tinyasr model: among that model's languages **checked in «Recognition languages» (R57)** — all of them unless changed. (Updated 2026-12-10, was: always among all of the model's languages.)

## Hotkey
- R4. Dictation hotkey is **⌥W** (Option+W).
- R5. Hold ⌥W ≥ 0.4 s → push-to-talk: release stops recording.
- R6. Tap ⌥W (< 0.4 s) → toggle: recording continues hands-free until the next ⌥W press.
- R7. Esc while recording cancels: nothing is transcribed or pasted. Esc is only captured while recording.
- R8. Hotkey works system-wide without Accessibility permission.

## Output
- R9. Recognised text is pasted into the frontmost app (clipboard + ⌘V); the previous clipboard contents are restored afterwards unless something else changed the clipboard meanwhile.
- R10. Text is cleaned before paste: trimmed, whitespace collapsed, `<unk>` markers removed; empty result → nothing pasted.
- R11. Recordings shorter than 0.3 s are discarded (accidental presses).
- R12. Without Accessibility permission the text stays on the clipboard and the menu shows a warning.

## Menu bar
- R13. Menu-bar only app (no Dock icon). Icon reflects state: loading / ready / recording (red) / transcribing (blue) / error (orange).
- R14. Short sounds on start (Tink), stop (Pop), cancel (Funk).
- R15. Menu shows the 10 latest dictations; clicking one copies it.
- R16. Menu links: open history JSON, open log, «Check for Updates…» (R54), grant Accessibility (when missing), reset error, quit.

## Live bar (overlay)
- R19. While recording, a floating bar appears at the **top-centre** of the screen under the mouse cursor. It never takes focus or mouse clicks, so the text still pastes into the app you were in.
- R20. The bar shows live text, a mic level meter and an m:ss timer. Before any text arrives it shows «Говорите… (Esc — отмена)».
- R20a. The bar is 720 px wide and grows downwards with the text (top edge fixed), up to half of the visible screen; beyond that the text auto-scrolls so the newest words stay visible. (Replaces the earlier 2-line «…tail» display, 2026-11-25.)
- R21. Live text comes from the **chosen model** (R47). Parakeet v3: FluidAudio's sliding-window streaming, window 4 s left / 1 s chunk / 0.5 s right: first words after ~1.5 s, updates every ~1 s. tinyasr: its own streaming (greedy), final words followed by the not-yet-final ones. It is a **preview only**: the pasted text always comes from the chosen model's final pass over the whole recording (Parakeet: full batch pass; tinyasr: R50).
- R22. After stop, the bar shows «Распознавание…», then hides as soon as the text is pasted. Cancel (Esc), too-short recordings and errors hide it immediately.

## Media while dictating
- R23. When recording starts and some app is playing media (Chrome, Spotify, Music…, i.e. the system "Now Playing" app), it is paused.
- R24. On release / stop / Esc the media resumes right away, but only if Mynah paused it and it is still paused (if I resumed it myself during the recording, Mynah does nothing). If nothing was playing, nothing is started.
- R25. Detection and control use the vendored `mediaremote-adapter` (BSD-3, `vendor/`, runs via `/usr/bin/perl` because macOS 15.4+ blocks MediaRemote for third-party apps). If it stops working on a future macOS, dictation keeps working without pause/resume.

## Settings window (2026-11-25)
- R26. Menu bar → «Настройки…» (⌘,) opens a settings window with pages: Главная, Словарь, Горячие клавиши, Звук, Окно и запуск. Every change applies immediately and is saved to `~/Library/Application Support/Mynah/settings.json`. Defaults reproduce the behaviour above (R4–R7, R14, R19, R23). A corrupted or older settings file never blocks startup: missing values fall back to defaults.
- R27. **Горячие клавиши**: four rebindable shortcuts — «Запись» (tap = toggle, hold = push-to-talk; default ⌥W — R4–R6), «Push to Talk» (hold to record, release to stop; default none), «Отмена» (default Esc — R7), «Отправить» (during a recording: paste + press Return; default none). Record by pressing the combo, ⌫ clears, ↺ restores the default. Global hotkeys are paused while recording a combo.
- R28. Always-on shortcuts (Запись, Push to Talk) need a modifier or an F-key; a combo already used by another action is rejected with its name. Отмена/Отправить may be bare keys because they are captured only while recording. A shortcut owned by another app is shown as a warning in the menu.
- R29. **Звук**: sound set Системные (Tink/Pop/Funk) / Мягкие (Morse/Purr/Bottle) / Выкл, volume slider (preview on change); microphone picker (system default or a specific device; a missing device falls back to the default); «Музыка во время записи»: Ставить на паузу (R23–R24) / Ничего не делать.
- R30. **Окно и запуск**: recording window Живой бар / Без окна (no bar, no live preview); «Запускать при входе в систему» (macOS login items); buttons to open the log and the data folder.
- R31. **Словарь**: replacements «что распозналось → на что заменить», applied to the final text before paste — case-insensitive, whole words only, any language; an empty target deletes the phrase.
- R32. **Главная**: stats over the whole history — words, average speed (WPM over speaking time), apps used, time saved vs typing at 40 WPM — and all recent dictations with the target app's icon/name and relative time; click copies the text. History entries now store the frontmost app at stop time (older entries load without it).
- R33. The app has a hidden main menu so ⌘C/⌘V/⌘X/⌘A/⌘Z and ⌘W work in the settings window.

## Interface language (2026-11-25)
- R34. The whole interface — menu-bar menu and status, live bar, settings window, shortcut names and validation messages, errors, durations, relative dates — is in **English by default**. Settings → General → Language switches it to **Русский** (and back); the choice is saved, applies immediately without restart, and older settings files open in English. Every text exists in both languages with matching placeholders (enforced by specs).
- R35. Settings page names in English: Home, Vocabulary, Shortcuts, Sound, General (Russian: Главная, Словарь, Горячие клавиши, Звук, Общие). The language picker lives on General. The macOS microphone permission prompt text is English. Russian labels quoted in R26–R32 are the Russian-mode labels.

## Distribution (2026-11-26)
- R36. Users install without cloning: a **signed (Developer ID) and notarized DMG** on GitHub Releases (drag to Applications), or Homebrew: `brew tap artem-babich/tap && brew trust artem-babich/tap && brew install --cask mynah` (current Homebrew refuses third-party casks until the tap is trusted). Gatekeeper opens it without warnings; the app inside is stapled so it also opens offline after being copied out of the DMG.
- R37. Requirements stated to users: macOS 14+, Apple Silicon or Intel — the app is one **universal** binary (arm64 + x86_64; updated 2026-11-26, was Apple Silicon only). The cask declares `macos: >= :sonoma` and no architecture limit; `zap` removes Mynah's settings/history and logs, not the shared FluidAudio model cache.
- R38. Releases come from `scripts/release.sh <version>`: dry run builds, tests, signs, notarizes app + DMG, checks Gatekeeper, signs the DMG for updates and writes `appcast.xml` (R55); `--publish` (only from an up-to-date, clean `main`, new tag) also tags `v<version>`, creates the GitHub Release with the DMG and `appcast.xml` and opens a PR in the tap with the new version/sha256.

## Name and paths
- R39. App name **Mynah**, bundle ID `xyz.babich.mynah`, repo `Artem-Babich/mynah`, cask `mynah`, data folder `~/Library/Application Support/Mynah`, logs `~/Library/Logs/Mynah`.

## Welcome checklist & icon (2026-11-26)
- R42. No permission prompts at launch. A **Welcome** window (one page) asks for permissions **one at a time**: 1) Microphone — button «Allow Microphone» (if denied: «Open System Settings»); 2) Accessibility — unlocks only after Microphone is granted; button «Allow Accessibility» adds Mynah to the list, then «Open System Settings»; 3) Speech model — download progress. Each row shows a live ✅ (permissions re-checked every second); when Accessibility is granted the window comes back to the front.
- R43. The window also explains usage (tap/hold the record shortcut, cancel shortcut, «more in Settings») and has a «Try it here» text field, enabled once microphone, accessibility and model are ready. Buttons: «Open Settings», «Finish».
- R44. The window opens on first launch, at any launch where Microphone or Accessibility is missing, and from the menu («How to use…»). Closing or finishing it marks it completed in settings.
- R46. After each recording the microphone is fully released (the audio engine is reset), so Bluetooth headsets such as AirPods return to full-quality audio and music plays at its normal volume.
- R45. App icon: a dark mynah with a yellow beak and eye patch singing white sound waves on an orange gradient (`resources/AppIcon.icns`, generated by `scripts/make-icon.swift`).

## Speech models (2026-12-06)
- R47. The speech model is picked from a list: **Parakeet v3** (default, 25 languages), **tinyasr en-ru-uk** (English, Russian, Ukrainian), **tinyasr bg-sr-hr-bs-sl-mk** (Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian). The picker is in the menu-bar menu (submenu «Speech model», the current one is checked) and in Settings → General. The choice is saved in `settings.json` and survives restarts; an older file or an unknown model id falls back to Parakeet.
- R48. tinyasr models are **not bundled** in the app or DMG: a model is downloaded the first time it is chosen (≈33–37 MB, plus the shared 2 MB Silero VAD file), from the tinyasr repository pinned to one commit (the same one the vendored library comes from), checked against a SHA-256 and unpacked into `~/Library/Application Support/Mynah/Models/tinyasr/`. Progress is shown like the Parakeet download (menu status and icon, Welcome checklist). A failed or damaged download is a model error («Reset error» retries); a file that fails the checksum is never written.
- R49. Choosing another model unloads the current one and loads (downloading if needed) the new one; dictation is unavailable while it loads, like at launch. A choice made during a recording or transcription takes effect after that dictation is finished. A download still running when another model is chosen is **cancelled** (2026-12-07): nothing half-downloaded is used — a tinyasr file is written only once it is complete and verified (R48), files of that model already complete stay and are reused; Parakeet's partial files stay in FluidAudio's cache and resume where they stopped when Parakeet is chosen again.
- R50. tinyasr recognition: punctuation and capitalization come from the model; the pasted text is its full-context second pass (beam 4) over the whole recording; the paragraph model (tinypar) is not used.
- R51. The tinyasr library (Rust, GPL-3.0-or-later) is vendored in `vendor/tinyasr` at a pinned commit (without its model files) and built from source for arm64 + x86_64 by `scripts/build-tinyasr.sh` (called by `scripts/build-app.sh`; `swift build`/`swift test` need it once). Building needs a Rust toolchain with both targets.
- R53. The Welcome checklist's step 3 «Speech model» (R42) has the same model picker as the menu and Settings (R47); each choice is labelled with its languages and download size. Parakeet starts downloading right away by default, as before. Choosing another model in step 3 starts downloading that model; the step's hint and progress then refer to it (from 0 %, never the previous model's ✅). The choice is the same `speechModel` setting, so the menu and Settings show it too. (2026-12-07)
- R57. Settings → General, under the speech model, has **«Recognition languages»** (Russian: «Языки распознавания») with one checkbox per language of the chosen **tinyasr** model, each labelled in its own language: en-ru-uk → English, Русский, Українська; bg-sr-hr-bs-sl-mk → Български, Српски (ћирилица), Srpski (latinica), Hrvatski, Bosanski, Slovenščina, Македонски (the model has Serbian in both scripts). Parakeet v3 has no language option, so the block is hidden for it. Mynah recognizes only in the checked languages — both the pasted text (full-context pass) and the live bar (starting from the first checked language in the model's order); a change applies from the next dictation, without restart or model reload. The choice is saved in `settings.json` **per model**, so switching models back and forth loses nothing; by default (and in older settings files) every language of the model is checked, as before. The last checked language cannot be unchecked. Why: with all three languages en-ru-uk kept hearing the owner's Russian as Ukrainian. (2026-12-10)

## Text polish (2026-12-24)
- R58. Settings → General and the menu-bar menu have a **«Text polish»** switch (Russian: «Полировка текста»), **off by default** (older settings files: off). When on, the final text — the full-context pass, after the cleanup of spaces/`<unk>` and the vocabulary replacements (R31), so the user's terms are kept — is lightly corrected right before pasting by a **local** model: punctuation, capital letters, fillers (um, uh, э, ну, типа…), accidental repeated words, obvious typos. It does not change other words or style, does not translate, keeps the language and alphabet (Serbian Cyrillic and Latin, Ukrainian, Russian, English…), and does not answer or carry out what was dictated («напиши стих» stays text). The text never leaves the Mac.
  - Model: **Qwen3-4B-Instruct-2507** (Apache-2.0), 4-bit GGUF (Q4_K_M, 2.5 GB), run by **llama.cpp** (MIT) on the GPU. **Not bundled**: turning the switch on downloads it once (pinned revision, SHA-256 checked) into `~/Library/Application Support/Mynah/Models/polish`; progress is shown next to the switch (with «Cancel download») and in the menu item; turning the switch off cancels the download (nothing half-downloaded is kept) or unloads the model. While on, the model stays loaded.
  - The pasted text is the **unpolished** one, at once, whenever the model is not ready yet (downloading, loading, failed); also when it fails, takes longer than **5 s**, or returns a suspicious result: empty, prompt markup, much shorter or longer, words that were not said or in another order (a word may only get a typo fixed — diacritics at any length, other letters only in words longer than 3 letters), a dropped word other than a filler or an accidental repeat, or letters of another Cyrillic alphabet. A dictation is never lost.
  - Only the final text is polished, once, right before the single paste; the live bar (R21) and its streaming are not touched. While polishing, the bar keeps showing «Transcribing…». Typical 1–2 sentence phrase: 0.2–0.7 s on Apple Silicon (M4 Pro).
  - **Apple Silicon only**: on Intel Macs the switch is greyed out with «Needs a Mac with Apple Silicon» (a 4B model on an Intel CPU cannot finish within the 5 s limit).
  - History stores the pasted text and, when polish changed it, the text before polish (`unpolishedText`, with vocabulary replacements applied).
  - A failed model load keeps the downloaded file (it passed its checksum); switching off and on retries.

## License (2026-12-06)
- R52. Mynah is licensed under the **GNU GPL v3.0 or later** (`GPL-3.0-or-later`, `LICENSE`; updated 2026-12-07, was v3.0), because it links the GPL tinyasr library; every own source file has an `SPDX-License-Identifier: GPL-3.0-or-later` header. The README states the license and credits tinyasr and its models (GPL-3.0-or-later), their training data YODAS (ESPnet, CC BY 3.0), Silero VAD (MIT), FluidAudio (Apache-2.0), mediaremote-adapter (BSD-3), Sparkle (MIT; its license file ships inside the app, 2026-12-07), the Parakeet v3 model (CC-BY-4.0), llama.cpp (MIT; its license file ships inside the app) and the text polish model Qwen3-4B-Instruct-2507 (Apache-2.0, downloaded, not bundled; 2026-12-24).

## Updates (2026-12-07)
- R54. Mynah updates itself with **Sparkle 2**. It checks for a new version automatically **once a day** (no "check automatically?" question first) and never installs anything without asking: a new version opens Sparkle's standard window (Install / Remind Me Later / Skip This Version); automatic silent installs are not offered. The menu-bar menu has «Check for Updates…» (Russian: «Проверить обновления…») to check right away.
- R55. The update feed is `appcast.xml` attached to the **latest GitHub Release** (`https://github.com/Artem-Babich/mynah/releases/latest/download/appcast.xml`). Its entry points at that release's notarized DMG, carries the version, the minimum macOS (14.0) and an **EdDSA signature** of the DMG; Sparkle refuses an update whose signature does not match the public key built into the app. `scripts/release.sh` signs the DMG, checks the signature against the app's public key and writes the appcast itself. The private signing key lives only on the release machine — in the git-ignored file `.sparkle-ed-key` (used for signing) with the original in the login Keychain — never in the repository.
- R56. The Homebrew cask declares `auto_updates true`, so a plain `brew upgrade` does not fight the app's own updates (it skips Mynah unless `--greedy`; naming it — `brew upgrade --cask mynah` — still upgrades it). Users of 0.4.0 and older have no updater yet and move to 0.5.0 via `brew upgrade --cask mynah` or the DMG; the 0.5.0 release notes say so.

## History & logs
- R17. Every dictation is stored newest-first in `~/Library/Application Support/Mynah/history.json`, capped at 500 entries; survives restarts; a corrupted file never blocks startup.
- R18. Log file: `~/Library/Logs/Mynah/Mynah.log`.

## Out of MVP (next stages)
- Modes with LLM post-processing, vocabulary hints for the model (boosting), meeting recording, more models in the list (R47), mouse-button shortcut, auto mic gain.
