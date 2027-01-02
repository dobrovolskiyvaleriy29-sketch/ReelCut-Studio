# Release gate — maintainer approval required

1. Confirm ownership and third-party origins of all first-party code. Keep CapCut-export-derived templates out until redistribution rights are established.
2. Completed: the owner selected MIT for independently authored ReelCut source and documentation. LICENSE names Valeriy Dobrovolskiy. Third-party licenses remain separate. The license does not itself grant permission to disclose private material or publish the repository.
3. Extract the reviewed source archive to a new non-sensitive directory, bootstrap from upstream, verify native libraries and run the source-only tests on a clean Apple Silicon/macOS 26 host.
4. Review actual native media, caption, overlay and export workflows, disabled/unavailable integration controls, and a zero-network runtime test before broad privacy or compatibility claims. Review model inference failures, source path handling and unconsented disclosures.
5. Add a public demo using generated geometric footage and synthetic speech only, or media with documented permission. Provide truthful screenshots, documentation and known limitations. Do not imply mobile app availability.
6. Use a neutral bundle identifier, separate private and public preferences, and a documented signed/notarized binary release path if distributing an app. Separately review GPL/LGPL obligations and dependencies before bundling.
7. After explicit approval, publish the audited source in the existing public repository with the approved LICENSE. Review changes before push; enable issues, private security reports and simple release notes. Submit the actual live repository link to any open-source support program without claiming usage, adoption or maintainership history that has not happened.

The source packer does not publish anything, does not carry over git history and excludes build output, customer projects, credentials and all model/binary/media files. A scan can reduce but never prove absence of confidential information; a human review is still required.
