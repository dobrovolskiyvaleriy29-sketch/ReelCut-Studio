# ReelCut Studio: portable project foundation

Version 0.11 implements a non-destructive primary timeline plus independent local video, photo and audio layers. Timeline editing is independent of both the desktop shell and the Python render engine. The original plan and media are never overwritten.

## Shared components
- `src/TimelineCore.swift`: Foundation-only frame-based document and validation, splitting/trimming/deletion/reordering, deterministic interval mapping, independent of SwiftUI/AppKit and machine paths.
- `src/StudioPlayback.swift`: AVFoundation playback adapter; can be reused on iOS. The desktop host supplies resolved local source URLs; the domain uses source ordinals and stable clip IDs.
- `Package.swift`: Swift package built from these same files. The timeline document is JSON schema v1, 30 fps. Cues remain in captions.json for legacy compatibility. Desktop stores edits separately in timeline.json and media-tracks.json; additional media uses the same frame clock, normalized visual coordinates, independent gain and painter order. Existing plans load unchanged. For future mobile projects the manifest should map source ordinals to imported copy/asset identifiers and use sandbox-relative locations or platform asset IDs.

## Desktop adapters
Mac SwiftUI shell, Vosk speech recognition model, Python/FFmpeg compositor, macOS fonts and Apple Vision face/person detection. CapCut integration is optional in the private desktop build; public source excludes unverified-provenance example templates. Live preview plays the assembled primary track; exact burned subtitles, color grade, and effects are visible in a short/full render. Native preview uses source audio rather than the final normalized/effected mix. The editor supports the analyzed primary footage and independently timed local overlays and audio. Additional visual items are ordered bottom-to-top and composited before captions. The native draft canvas previews layer placement and local media playback; final 540p/1080p preview is authoritative. It is not yet a general unlimited-track NLE, or a mobile app. Trial exports remain caption-only and untrimmed. Manual timeline changes are disabled in the cinematic graphics mode because old effect intervals would no longer align. Existing CapCut editable export is restricted with timeline edits, custom fonts or additional tracks.

## iOS
Reuse the Swift package and AVFoundation playback; replace AppKit file pickers with PhotosPicker/document importer and sandboxed media handling, SwiftUI adaptive workspace and touch timeline. Introduce native composition/export/Metal renderer & speech adapter with offline model packaging; isolate assets, transcribe in background, persist project manifest and recover interrupted export. Verify on actual iPhone hardware. No desktop Python subprocesses or CapCut dependency.

## Android
Keep JSON timeline schema and frame semantics; implement equivalent Kotlin model, Media3/MediaCodec playback/export, Android speech/font adapters, cross-platform fixture parity. The Swift package is not an Android runtime. Mobile app builds are future work.

## Before making a public repository
Publish only reviewed source, synthetic fixtures, and documentation. Do not publish original footage, projects, API keys, environment config, personal fonts, bundled binary dependencies or customer data. Audit licensing and provide reproducible dependency installers/model checksums and attribution (including FFmpeg distribution choices, Vosk models, Python libraries, and any bundled model resources). System fonts are used locally; do not redistribute them. Optional local Bella Script CYR is never bundled; Georgia italic is fallback. Choose a software license after dependency audit; add issue templates, signed/verified build instructions, English localization, accessibility, and contributor docs. Do not claim mobile support until compiled and tested.
