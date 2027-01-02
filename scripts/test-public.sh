#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
P=/opt/homebrew/opt/python@3.13/bin/python3.13
mkdir -p build
export PYTHONPATH="$PWD/assets/lib${PYTHONPATH:+:$PYTHONPATH}"
swift build
for t in test_export_format test_4k_export test_depth test_glyph_depth test_safe_zone test_font_choices test_cinematic test_cinema_ai test_timeline test_media_tracks test_script_takes test_hand_tracking test_real_map; do
  if [[ -f "tests/$t.py" ]]; then "$P" -B "tests/$t.py"; fi
done
# The following local integration checks require excluded CapCut samples:
# test_caption_styles.py, test_cover.py, test_trials.py.
