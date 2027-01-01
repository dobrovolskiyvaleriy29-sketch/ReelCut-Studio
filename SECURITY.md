# Security and privacy

This is development-stage software; no formal security audit or compatibility guarantee has been completed.

Report suspected security issues privately to the maintainer through the repository's private vulnerability-reporting mechanism once the repository and that feature are enabled. Do not publish credentials, exploit-ready data, original footage, private local paths or client records in issue trackers. Include version and a minimal synthetic repro.

The app opens and analyzes local media using FFmpeg and local recognition tools. It stores derived project data, including transcripts and source file references, on disk. These project directories should be treated as private. Remove them deliberately if you no longer want the app's derived data. Do not distribute whole project folders without review.

Dependency setup needs Internet access. Runtime text and video processing uses local tools, but review each separately installed package's telemetry/runtime behavior before claiming an air-gapped or audited deployment. For sensitive work, test in an environment where network access is denied and use authorized media only. A future public binary must be signed and notarized independently.
