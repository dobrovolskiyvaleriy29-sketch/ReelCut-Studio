#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
P=/opt/homebrew/opt/python@3.13/bin/python3.13
mkdir -p build
swift build
for t in test_safe_zone test_font_choices test_cinematic test_cinema_ai test_timeline test_media_tracks; do
  if [[ -f "tests/$t.py" ]]; then "$P" -B "tests/$t.py"; fi
done
# The following local integration checks require excluded CapCut samples:
# test_caption_styles.py, test_cover.py, test_trials.py.
