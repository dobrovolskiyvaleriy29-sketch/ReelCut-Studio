# Third-party components (source release candidate)

This source-only package does not redistribute dependency wheels, models, dylibs, executables, system fonts or CapCut example templates. Build instructions download separately from upstream. Keep license/notice files from upstream packages in any binary distribution and perform a separate legal/licensing review before redistributing binaries. These dependency notices are separate from the MIT license for independently authored ReelCut source and documentation, and do not relicense upstream dependencies.

| Component | Version / role | License and upstream |
|---|---|---|
| NumPy | 2.5.5, numerical processing | BSD-3-Clause and bundled component notices; [license](https://github.com/numpy/numpy/blob/main/LICENSE.txt), [wheel](https://pypi.org/project/numpy/2.5.5/) |
| Pillow | 13.0.0, image processing/typography | MIT-CMU and bundled component notices; [license](https://github.com/python-pillow/Pillow/blob/main/LICENSE), [wheel](https://pypi.org/project/pillow/13.0.0/) |
| ONNX Runtime | 1.32.0, local VAD inference | MIT, plus third-party notices; [license](https://github.com/microsoft/onnxruntime/blob/main/LICENSE), [wheel](https://pypi.org/project/onnxruntime/1.32.0/) |
| Silero VAD | 6.3, ONNX model | MIT per [upstream license](https://github.com/snakers4/silero-vad/blob/master/LICENSE) and [package](https://pypi.org/project/silero-vad/6.3/); retain upstream notices and independently verify distribution rights for the downloaded weight file |
| Vosk API | 0.3.44 public macOS universal wheel, native recognition library | Apache-2.0; [upstream](https://github.com/alphacep/vosk-api), [wheel](https://pypi.org/project/vosk/0.3.44/) |
| Vosk Russian small model | vosk-model-small-ru-0.22 | Apache-2.0 as stated by [official model catalog](https://alphacephei.com/vosk/models) |
| RNNoise / pyrnnoise | 0.4.6 wheel, native noise reduction | [RNNoise](https://gitlab.xiph.org/xiph/rnnoise) BSD-style, [pyrnnoise](https://github.com/pengzhendong/pyrnnoise) Apache-2.0; review actual bundled library/weight notices; [wheel](https://pypi.org/project/pyrnnoise/0.4.6/) documents macOS 26 minimum |
| whisper.cpp (optional) | locally installed CLI, secondary transcript alignment | MIT; [upstream](https://github.com/ggml-org/whisper.cpp) |
| Whisper (optional) | quantized large-v3-turbo q5_0 in GGML format | MIT for original code/weights per [OpenAI](https://github.com/openai/whisper); [conversion/model distribution](https://github.com/ggml-org/whisper.cpp/tree/master/models), [publisher repository](https://huggingface.co/ggerganov/whisper.cpp) |
| FFmpeg / ffprobe | Homebrew-provided executables, baseline observed 9.0.1 | Build-specific LGPL/GPL; installed baseline includes GPL features (libx264 etc.). See [legal page](https://ffmpeg.org/legal.html). Not redistributed in source package. |
| Python / Swift / macOS frameworks | local runtime and native UI | [Python](https://docs.python.org/3/license.html), [Swift](https://www.swift.org/community/license/), Apple SDK terms; no redistribution by this source package. |

Helvetica Neue and optional other native typefaces are loaded from the user's macOS installation. No proprietary font file is packaged; do not copy Apple's fonts or optional user-installed script fonts into the repository. CapCut and HappyWan are names of independent products, not endorsements or affiliations; legacy CapCut sample-format templates are withheld pending provenance review.

Pinned wheel checksums come from publishers' release-file records on PyPI. The Vosk model file manifest and optional Whisper weight checksum additionally match the existing tested local model bytes. The Vosk and RNNoise native-library hashes and Silero ONNX weight hash from the verified public wheels match the tested desktop baseline exactly. Bootstrap checks these hashes before loading. The complete public build still requires a clean-host release test.

## Optional extensions in 0.11.12

- [HyperFrames](https://github.com/heygen-com/hyperframes), 0.10.86, Apache-2.0 per the installed upstream package metadata. The separate npm lock is for local installation only; the application does not distribute the runtime, Chromium/Chrome or GSAP vendor files. See upstream [GSAP terms](https://gsap.com/standard-license/) and Chrome terms before distributing any binary.
- [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) and [Qwen2.5-1.5B-Instruct-GGUF](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) (upstream model terms): optional local model/runtime. Do not redistribute model weights in this source package.
- [Model Context Protocol Python SDK](https://github.com/modelcontextprotocol/python-sdk) and transitive dependencies: optional separate local environment; retain upstream notices.
- [Openverse](https://openverse.org/) and [Pexels](https://www.pexels.com/api/): external search services, each returned item has its own license, attribution and use conditions; no API key or search results are bundled.
- OpenStreetMap data: ODbL, [copyright and attribution](https://www.openstreetmap.org/copyright). The application imports a user-selected local .osm file; no map dataset is redistributed.
- Inter and optional script fonts are loaded from the user's system if installed; no font files are included.
