# Optional local extensions

The base source preview is usable without these. Install only the extensions you need from upstream. The public build uses a separate project folder (Movies/ReelCut Studio), application-support directory (Library/Application Support/ReelCut Studio), and Keychain service.

## Motion graphics and local maps

Install Node.js and Google Chrome from their official distributions. HyperFrames is pinned to 0.10.86 with a registry-only npm lock. From the repository root:

```sh
R="$HOME/Library/Application Support/ReelCut Studio/HyperFrames-0.10.86"
mkdir -p "$R"
cp scripts/hyperframes/package.json scripts/hyperframes/package-lock.json "$R/"
npm ci --prefix "$R"
```

This retrieves upstream runtime packages under their terms. The app uses the locally installed Google Chrome executable at its standard macOS location for rendering. Nine motion-graphics templates render transparent local clips. Real map rendering imports a user-selected .osm XML extract, keeps OpenStreetMap attribution, and does not calculate routes or travel times. No map extracts are bundled.

## Local AI editor

Install the official llama.cpp CLI (for example via Homebrew). Obtain the Q4_K_M GGUF from the [Qwen publisher](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF), verify the exact file, and place it at:

```
~/Library/Application Support/ReelCut Studio/Models/qwen2.5-1.5b-instruct-q4_k_m.gguf
```

Expected size 1,117,320,736 bytes; tested SHA-256: `6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e`. Inference is optional, local, and proposes edits for confirmation. The source tree contains no model weights.

## MCP integration (explicit opt-in)

Install the separate SDK environment only if using MCP. The dependency file records versions exercised locally, not a binary distribution.

```sh
M="$HOME/Library/Application Support/ReelCut Studio/MCP"
mkdir -p "$M"
/opt/homebrew/opt/python@3.13/bin/python3.13 -m venv "$M/venv"
"$M/venv/bin/python" -m pip install -r scripts/mcp-requirements-lock.txt
```

Register a stdio server in your MCP client with executable `$M/venv/bin/python` and arguments `-B`, absolute path to the public build's `Contents/Resources/engine/reelcut_mcp.py`. No listener port is opened. In ReelCut, explicitly enable access for the current project; access expires after 30 minutes or on revocation. The client receives selected project speech and timings, so do not enable this for private footage unless the client is authorized. Proposed edits require confirmation in ReelCut.

## Smart image suggestions

Openverse is available without a key; the optional Pexels provider requires your own API key (availability depends on Pexels). Actual provider requests contain chosen search keywords; selected image downloads contact the provider. Inspect license and attribution information before including an image in a published video. The editor does not upload the source clip.

## Export notes

4K vertical MP4 uses Apple VideoToolbox encoding. Source-rate means the supported nominal source cadence up to 30 fps, otherwise the 30-fps timeline clock; no optical-flow interpolation. Text styling uses the internal work canvas and source details depend on source resolution and crop. The prior 1080p/30 fps workflow remains supported. CapCut proprietary templates are excluded from this public source build.
