# Kirami offline ASR plugin notices

The optional offline realtime subtitle plugins (`plugins/asr`) install and run
the following separately distributed components. They are never bundled into
the Kirami installer or main Release directory.

## Lightweight CPU Streaming Pack (`zipformer_zh_en_cpu`)

- `kirami-asr.exe` (Kirami sidecar): built from `tools/kirami-asr` and
  `tools/kirami-asr-common` in the Kirami repository.
- sherpa-onnx v2.0.4 (`sherpa-onnx-c-api.dll`): Apache License 2.0,
  https://github.com/k2-fsa/sherpa-onnx
- ONNX Runtime (`onnxruntime.dll`, `onnxruntime_providers_shared.dll`):
  MIT License, https://github.com/microsoft/onnxruntime
- X-ASR 480ms streaming zh-en int8 model:
  `sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-int8-2026-06-05`,
  Apache License 2.0, https://github.com/Gilgamesh-J/X-ASR and
  https://huggingface.co/GilgameshWind/X-ASR-zh-en

## Precision Multilingual Vulkan Pack (`sensevoice_multi_vulkan`)

- `kirami-asr-sensevoice.exe` (Kirami sidecar): built from
  `tools/kirami-asr-sensevoice` and `tools/kirami-asr-common` in the Kirami
  repository. Links statically against `ggml` / `ggml-vulkan` and uses only
  the system graphics driver's `vulkan-1.dll` at runtime (no Vulkan SDK is
  bundled).
- FunASR `runtime/llama.cpp` design reference: MIT License,
  https://github.com/modelscope/FunASR
- `ggml` / `llama.cpp` (commit `803b7fcae893e9caaee3921779628fef83ac0965`,
  `ggml 0.18.1`): MIT License, https://github.com/ggml-org/llama.cpp
- SenseVoice-Small Q8 GGUF (`sensevoice-small-q8.gguf`): listed as
  Apache License 2.0 on https://huggingface.co/FunAudioLLM/SenseVoiceSmall-GGUF
  (derived from https://github.com/FunAudioLLM/SenseVoice; upstream model card
  terms apply).
- FSMN-VAD GGUF (`fsmn-vad.gguf`): listed as Apache License 2.0 on
  https://huggingface.co/FunAudioLLM/fsmn-vad-GGUF.

License texts and source links are provided by the upstream projects.
