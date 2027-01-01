# Contributing

ReelCut aims to let more people create accessible, captioned videos without a recurring cloud subscription. Help is welcomed after the repository is published.

- File an issue with version, macOS version, expected/actual behavior and a small synthetic or personally authorized sample. Never submit confidential footage, customer details, API keys or full project directories.
- Prefer one focused PR with a regression test. Describe UI behavior and verify preview/export agreement.
- Keep timeline edits non-destructive; 30-fps frame ranges are half-open and the original files must never be changed by an export.
- Keep personal data, media files, downloaded models and build products out of version control. Use synthetic fixtures.
- Build the macOS app locally and run the source-only tests. For shared model changes, run Swift package checks.
- Before introducing a dependency, document its source, version, download checksum, terms and purpose. No generated or downloaded assets should enter a public repository by default.
- Maintain Russian/English user-facing copy and accessibility labels; additional localization is an open opportunity.

First-party contributions are provided under the project’s [MIT License](LICENSE). Submit only work you are authorized to contribute; preserve third-party notices and discuss any additional license requirements before opening a pull request.
