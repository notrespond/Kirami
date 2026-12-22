# kirami-asr (phase 1 sidecar)

Standalone Windows x64 sidecar for Kirami's local offline live captions:
WASAPI Process Loopback -> 16 kHz mono float32 PCM -> sherpa-onnx streaming
Zipformer2 transducer (X-ASR zh-en 480 ms no-punct int8, CPU only).

The sidecar is **not** part of the Flutter runner/installer build. It is built
separately under `build/kirami-asr/` and later packaged as an on-demand plugin.

## Build (phase 1)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\prepare_kirami_asr.ps1
powershell -ExecutionPolicy Bypass -File scripts\build_kirami_asr.ps1
```

Artifacts in `build/kirami-asr/Release/`:

- `kirami-asr.exe`
- `sherpa-onnx-c-api.dll`
- `onnxruntime.dll`
- `onnxruntime_providers_shared.dll`

The dependency cache lives in `build/kirami-asr-deps/` (ignored by git). No
sherpa/onnxruntime/model files are written into `build/windows/x64/runner/Release`.

## Packaging (phase 2 plugin)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\package_kirami_asr.ps1
```

This creates the on-demand plugin artifacts under ignored `dist\asr\`:

- `runtime\kirami-asr-runtime-2.0.4-1-win-x64.zip` (sidecar exe + 3 runtime DLLs + NOTICE)
- `models\zh_en\kirami-asr-zh-en-2026-06-05.zip` (4 required model files + optional bpe + NOTICE)
- `asr-manifest.json` (schema 1, sizes/SHA-256; Aliyun IP+HTTP mirror, HTTPS domain and GitHub Release URLs)

The manifest and zips are deployed to `/var/www/kirami/asr/` on the Aliyun
server (`/kirami/asr/...` on IP HTTP/HTTPS, `/asr/...` on the HTTPS domain).
`scripts\nginx\kirami-asr-ratelimit.conf` documents the nginx `limit_rate 2m`
/ `limit_conn 2` snippet. Nothing is uploaded by the script itself. The
Flutter app verifies SHA-256 after download and never bundles these files into
the main installer.

## Protocol (UTF-8 NDJSON)

`stdout` carries protocol lines only (UTF-8, no BOM, one JSON object per line).
Diagnostics go to `stderr`. `stdin` accepts one JSON command per line:

- `start`: `{"type":"start","epoch":1,"pid":1234,"modelDir":"C:\\path","threads":2,"endpoint":{"rule1":1.0,"rule2":0.65,"rule3":4.5}}`
  - Optional `decodingMethod` (default `greedy_search`; `modified_beam_search` is also accepted per request for benchmarking/future model upgrades) and `maxActivePaths` (default `4`, clamped 1..8, used by `modified_beam_search`).
- `reset`: `{"type":"reset","epoch":2}` (clears buffered PCM, stream state and partial text; new epoch)
- `stop`: `{"type":"stop"}`

`stdout` events:

- `{"type":"ready","protocol":1,"epoch":1,"sampleRate":16000,"model":"...","threads":2,"endpoint":{...},"capture":{"sampleRate":16000,"channels":1,"bits":32,"bufferMs":20,"float":true,"direct16k":true,"autoConverted":true}}`
- `{"type":"partial","epoch":1,"seq":1,"sentenceId":1,"text":"..."}`
- `{"type":"final","epoch":1,"seq":2,"sentenceId":1,"text":"..."}`
- `{"type":"error","epoch":1,"code":"...","message":"...","fatal":true}`

Error codes: `UNSUPPORTED_OS` (reserved for explicit build check),
`INVALID_COMMAND`, `INVALID_JSON`, `TARGET_PROCESS_NOT_FOUND`,
`AUDIO_ACTIVATION_FAILED`, `AUDIO_INIT_FAILED`, `AUDIO_CAPTURE_LOST`,
`MODEL_FILES_MISSING`, `MODEL_LOAD_FAILED`, `INTERNAL_ERROR`.

Launch with `--parent-pid=<pid>` so the sidecar also watches the parent
process handle; stdin EOF and parent exit both terminate the sidecar. In phase
2 the Flutter main process additionally assigns the child to a Windows Job
Object with `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`.

## Decoding and hotwords notes

The default online transducer decoder remains `greedy_search` on 2 CPU
threads. `modified_beam_search` (`max_active_paths = 4`) was benchmarked in
the same real-time sidecar: CPU rose only slightly (~0.03-0.05 core), first
partial latency and RSS were essentially unchanged, but on the official
long-utterance clips the forced 4.5s endpoint followed by a short trailing
phrase could lose that trailing utterance in the real sidecar (observed on
official clip 1 and clip 3), and mixed short-word accuracy was not
consistently better. The optional `decodingMethod` field keeps
`modified_beam_search` available for future model/runtime upgrades without
shipping that regression as the default.

The model is a streaming Zipformer2 transducer, so sherpa-onnx's own
contextual-biasing path exists for `modified_beam_search`, but the packaged
model directory only contains `bpe.model` (no `bpe.vocab`) and raw-word
hotwords fail validation without `bpe.vocab`; `greedy_search` rejects
hotwords outright. No production hotwords interface is exposed until a
verified `bpe.vocab` (or a non-hacky client tokenizer contract) can be shipped
without breaking existing plugins.

## WASAPI notes

- `VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK` (`VAD\Process_Loopback`) does not
  support `GetMixFormat`; explicit formats are tried with
  `AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
  AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY`.
  Buffer duration prefers 20 ms, falls back to 40 ms and then 200 ms; the
  engine delivers event-driven 10 ms packets (measured QPC latency ~10-11 ms).
  On the test machine the first attempt (16 kHz mono float32) succeeds
  directly; fallbacks to 48/44.1 kHz PCM16/float32 use an in-process linear
  resampler.
- The inference loop wakes on each capture packet and feeds up to 80 ms per
  `AcceptWaveform` call immediately (no artificial fill delay); queued PCM is
  capped at 2 s and the protocol line is flushed after every event. `stderr`
  logs a compact `engine stats` / `capture stats` summary on stop (feed/decode
  timings and packet/QPC latency) for diagnostics.
- `AUDCLNT_BUFFERFLAGS_SILENT` never reads the audio buffer; zeros are fed to
  keep stream timing/endpointing continuous.
- Device invalidation / capture loss reports `AUDIO_CAPTURE_LOST` with the
  HRESULT and exits cleanly.
