# Security and privacy

This is development-stage software; no formal security audit or compatibility guarantee has been completed.

Report suspected security issues privately to the maintainer through the repository's private vulnerability-reporting mechanism once the repository and that feature are enabled. Do not publish credentials, exploit-ready data, original footage, private local paths or client records in issue trackers. Include version and a minimal synthetic repro.

The app opens and analyzes local media using FFmpeg and local recognition tools. It stores derived project data, including transcripts and source file references, on disk. These project directories should be treated as private. Remove them deliberately if you no longer want the app's derived data. Do not distribute whole project folders without review.

Dependency setup needs Internet access. Runtime text and video processing uses local tools, but review each separately installed package's telemetry/runtime behavior before claiming an air-gapped or audited deployment. For sensitive work, test in an environment where network access is denied and use authorized media only. A future public binary must be signed and notarized independently.

Optional stock search sends typed or confirmed search keywords to the selected providers, not video files. It can download selected images. Pexels credentials are stored in macOS Keychain for the app bundle. The optional local MCP bridge is disabled until enabled for one project, expires after 30 minutes, exposes transcript/timing and proposals but not media files, and requires explicit review of edits. Treat a connected MCP client as having access to the shared transcript and never enable it in a confidential project unless appropriate. The local Qwen editor ranks candidate edits, not arbitrary shell commands. Map import is local; use authorized data and preserve attribution. No model or credential is included in this release.
