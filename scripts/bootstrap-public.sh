#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in ""|--whisper) ;; *) echo "Usage: $0 [--whisper]" >&2; exit 2;; esac
[[ "$(uname -m)" == arm64 && "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]] || { echo "Public candidate: Apple Silicon and macOS 26 required." >&2; exit 2; }
PY=/opt/homebrew/opt/python@3.13/bin/python3.13
[[ -x "$PY" && -x /opt/homebrew/bin/ffmpeg && -x /opt/homebrew/bin/ffprobe ]] || { echo "Install Homebrew python@3.13 and ffmpeg first." >&2; exit 2; }
xcode-select -p >/dev/null
# Never follow the private development checkout's installed-app symlink.
[[ ! -L assets ]] || { echo "Run from an extracted public source directory, not an installed assets link." >&2; exit 2; }
if [[ -d assets ]]; then
  echo "assets already exists. To preserve prior data, build from a new source extraction." >&2; exit 2
fi
tmp="$(mktemp -d "$PWD/.setup.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/wheels" "$tmp/assets/lib" "$tmp/assets/vosk"
"$PY" -m pip --isolated download --no-deps --only-binary=:all: --require-hashes --index-url https://pypi.org/simple -r scripts/requirements-public.lock -d "$tmp/wheels"
"$PY" -m pip --isolated install --no-index --find-links "$tmp/wheels" --no-deps --require-hashes --target "$tmp/assets/lib" -r scripts/requirements-public.lock
"$PY" - "$tmp/assets" <<'PY'
import pathlib, shutil, sys
root=pathlib.Path(sys.argv[1])
def unique(glob):
    paths=list((root/"lib").rglob(glob))
    if len(paths)!=1:
        raise SystemExit("Expected exactly one upstream native library: "+glob)
    return paths[0]
vosk=[p for p in (root/"lib"/"vosk").glob("libvosk.*") if p.suffix in (".dyld",".dylib")]
if len(vosk)!=1:
    raise SystemExit("Missing or ambiguous Vosk library in public wheel")
shutil.copy2(vosk[0], root/"vosk"/"libvosk.dyld")
shutil.copy2(unique("librnnoise.dylib"),root/"lib"/"librnnoise.dylib")
PY
# Exact library/model file checks against the tested desktop baseline.
(
 cd "$tmp/assets"
 cat <<'SUM' | shasum -a 256 -c -
82fdfba0dde392a7dbba70f9c1a17f6e3da27a50444a9f53939508525a1e6fdf  vosk/libvosk.dyld
b0b0f3c038b8106f04c638596bd8d6594bddaeeaef5db39c5b401de80334efee  lib/librnnoise.dylib
f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31  lib/silero_vad/data/silero_vad.onnx
SUM
)
curl --fail --location --retry 2 --proto '=https' -o "$tmp/vosk.zip" https://alphacephei.com/vosk/models/vosk-model-small-ru-0.22.zip
# Verify exactly the files used by the private baseline, and do not unpack arbitrary extra entries.
"$PY" - "$tmp/vosk.zip" "$tmp/assets/vosk-model-small-ru-0.22" scripts/vosk-model-small-ru-0.22.sha256 <<'PY'
import hashlib,pathlib,sys,zipfile
z,dst,manifest=map(pathlib.Path,sys.argv[1:])
with zipfile.ZipFile(z) as archive:
    for line in manifest.read_text().splitlines():
        checksum,file=line.split(None,1)
        rel=pathlib.PurePosixPath(file)
        if rel.is_absolute() or ".." in rel.parts:
            raise SystemExit("Invalid model path")
        name="vosk-model-small-ru-0.22/"+rel.as_posix()
        info=archive.getinfo(name)
        if info.file_size>100_000_000:
            raise SystemExit("Model entry exceeds expected bounds")
        data=archive.read(info)
        if hashlib.sha256(data).hexdigest()!=checksum:
            raise SystemExit("Model checksum mismatch: "+name)
        p=dst/pathlib.Path(*rel.parts)
        p.parent.mkdir(parents=True,exist_ok=True)
        p.write_bytes(data)
PY
if [[ "${1:-}" == --whisper ]]; then
  [[ -x /opt/homebrew/bin/whisper-cli ]] || { echo "Install Homebrew whisper.cpp first." >&2; exit 2; }
  curl --fail --location --retry 2 --proto '=https' -o "$tmp/assets/turbo.bin" https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin
  echo "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2  $tmp/assets/turbo.bin" | shasum -a 256 -c -
fi
swiftc -O src/Faces.swift -o "$tmp/assets/faces"
swiftc -O src/Mask.swift -o "$tmp/assets/mask"
swiftc -O src/HandPose.swift -o "$tmp/assets/handpose"
"$PY" -I -S - "$tmp/assets" <<'PY'
import ctypes,sys,pathlib
a=pathlib.Path(sys.argv[1]);sys.path.insert(0,str(a/"lib"))
import numpy,PIL,onnxruntime as ort
if hasattr(ort,"disable_telemetry_events"):ort.disable_telemetry_events()
assert (numpy.__version__,PIL.__version__,ort.__version__)==("2.5.5","13.0.0","1.32.0")
s=ort.InferenceSession(str(a/"lib/silero_vad/data/silero_vad.onnx"),providers=["CPUExecutionProvider"])
assert len(s.get_inputs())==3
v=ctypes.CDLL(str(a/"vosk/libvosk.dyld"));v.vosk_model_new.restype=ctypes.c_void_p;v.vosk_model_new.argtypes=[ctypes.c_char_p]
v.vosk_model_free.argtypes=[ctypes.c_void_p]
m=v.vosk_model_new(str(a/"vosk-model-small-ru-0.22").encode());assert m
v.vosk_model_free(m)
r=ctypes.CDLL(str(a/"lib/librnnoise.dylib"));assert r.rnnoise_get_frame_size()==480
print("Native dependencies and ONNX model load successfully.")
PY
mv "$tmp/assets" assets
echo "Prepared local assets. Run bash scripts/build-public.sh."
