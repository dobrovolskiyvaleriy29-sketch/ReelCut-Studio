# ReelCut Studio

[Русская версия](README.ru.md)

**Source preview 0.11.12 — macOS, Apple Silicon.** ReelCut is a local-first video editor for vertical, short-form videos. It focuses on accessible captions and fast, repeatable editing workflows for creators, educators and small teams.

![ReelCut Studio demo: subtitle styles, non-destructive timeline, independent media tracks and 1080p export](docs/ReelCut-Studio-demo.gif)

*10-second silent overview of the earlier 0.11.0 build using a synthetic project, native editor UI components and actual ReelCut render output. No customer footage.*

## Features

- Russian speech recognition with timestamps, automatic pause removal, manual caption editing and styled accents.
- Visual previews of subtitle styles; separate typeface choices for regular text and accents.
- 9:16 video editing, non-destructive splitting/trimming/reordering, synchronized speech and subtitle timing.
- Independent video, image and audio tracks, plus compositing and volume controls (in the 0.11 development version).
- Full HD and vertical 4K (2160 × 3840) H.264 MP4 export, source-rate/24/25/30 fps choices, SRT and trial variants; hardware encoding on Apple Silicon.
- Per-frame person segmentation for titles and accents behind the presenter, glyph-visibility checks, centered Instagram-safe typography and a Reels UI preview overlay.
- TXT/Markdown script guidance for repeated-take selection (up to ten minutes of script-guided input), while preserving unscripted speech for review.
- Stock image suggestions from Openverse and optional Pexels, animated motion graphics, local OpenStreetMap XML maps and hand-tracked visual overlays.
- Local AI editing suggestions, reusable appearance presets, and an opt-in local MCP interface with explicit review before edits.
- A versioned frame-based Swift project core for future shared desktop/mobile components.

The desktop app currently depends on local macOS frameworks, local fonts, Homebrew and Python. This is not yet an iOS or Android app. Recognition is currently primarily Russian; international localization is a contribution opportunity. There is no requirement to use a paid AI service. Optional image search uses external services; local extensions require separately installed dependencies. Only import media you have the right to use.

## Build locally

The dependency profile has been exercised on Apple Silicon with macOS 26.7.3, Python 3.13 and FFmpeg 9.0.1. Start with macOS 26 and Apple Silicon for the first public beta; earlier macOS versions and Intel are not verified. The new source preview was built and tested with the installed dependency profile. A clean-machine bootstrap remains to be verified.

Install official developer tools and Homebrew using their official instructions. Then:

```sh
xcode-select --install
brew install python@3.13 ffmpeg
bash scripts/bootstrap-public.sh
bash scripts/build-public.sh
open build/ReelCut-Studio.app
```

Optional higher-accuracy second transcription pass: on a fresh extraction, install `whisper.cpp` and use the following bootstrap **instead of** the plain bootstrap above:

```sh
brew install whisper.cpp
bash scripts/bootstrap-public.sh --whisper
```

Existing setup directories are intentionally preserved instead of overwritten; for a new dependency setup use a fresh extraction. Setup obtains pinned model weights and dependency wheels from their upstream publishers, checks SHA-256 hashes, compiles helper executables and verifies the local runtime. No developer machine assets, original media, prebuilt application, private fonts or third-party binaries are distributed in this source package. The app processes selected media using local tools; see [third-party notices](THIRD_PARTY_NOTICES.md) for runtime dependencies and limits of this statement.

The build is locally ad-hoc signed, not notarized for distribution. Do not bypass macOS security warnings or remove quarantine on untrusted downloads. A future distributed binary needs a separately tested signing/notarization process and dependency-license review.

See [Optional features](docs/OPTIONAL_FEATURES.md) for local motion graphics, Qwen, MCP, and stock image search configuration. The default install does not download those optional runtimes or models.

## Basic workflow

1. Open the app, import a local video, choose a style and analyze speech.
2. Edit captions and use the timeline to adjust the main cut. Add local overlay or audio files if needed.
3. Render a quick sample; choose Full HD or 4K and a frame rate, then export MP4 or SRT. Editing uses the existing 30-frame/s time grid; the output samples frames at the selected rate without optical-flow interpolation. 4K uses original-resolution media, but crop, text layers and lower-resolution assets limit effective detail.

The source package deliberately excludes two proprietary-format CapCut example templates pending provenance review. The independent MP4/SRT workflow is supported; any legacy adapter UI may be unavailable in this source build. There is no need for CapCut.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), and [MOBILE-ARCHITECTURE.md](MOBILE-ARCHITECTURE.md). The portable Swift module can be built with `swift build`. Run the supplied stand-alone tests with `bash scripts/test-public.sh` after dependency setup. Legacy CapCut-specific integration tests remain in source for reference but are not part of the source-only test runner.

## Publication status

The independently authored ReelCut source and documentation are licensed under the [MIT License](LICENSE), copyright Valeriy Dobrovolskiy. Third-party dependencies retain their own licenses; see [third-party notices](THIRD_PARTY_NOTICES.md). This is a published source preview, not a notarized application installer. Earlier macOS and Intel systems, and mobile clients, are not verified. Never include example footage, client data or third-party artifacts without documented redistribution rights.
