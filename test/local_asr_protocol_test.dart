import 'dart:convert';

import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/asr_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encodes start/reset/stop commands as NDJSON objects', () {
    final start = jsonDecode(
      encodeAsrStart(
        epoch: 3,
        pid: 4242,
        modelDir: r'C:\data\模型',
        threads: 4,
        rule1: 1.2,
        rule2: 0.8,
        rule3: 5.5,
      ),
    ) as Map<String, dynamic>;
    expect(start['type'], 'start');
    expect(start['epoch'], 3);
    expect(start['pid'], 4242);
    expect(start['modelDir'], r'C:\data\模型');
    expect(start['threads'], 4);
    expect(start['endpoint'], {'rule1': 1.2, 'rule2': 0.8, 'rule3': 5.5});

    expect(jsonDecode(encodeAsrReset(9)), {'type': 'reset', 'epoch': 9});
    expect(jsonDecode(encodeAsrSetLanguage('yue', epoch: 4)), {
      'type': 'set_language',
      'language': 'yue',
      'epoch': 4,
    });
    expect(jsonDecode(encodeAsrStop()), {'type': 'stop'});
  });

  test('uses tuned endpoint defaults when not overridden', () {
    final start = jsonDecode(
      encodeAsrStart(
        epoch: 1,
        pid: 42,
        modelDir: r'C:\model',
        threads: 2,
      ),
    ) as Map<String, dynamic>;
    expect(start['endpoint'], {'rule1': 1.2, 'rule2': 0.9, 'rule3': 8.0});
  });

  test('parses ready/partial/final/error with UTF-8 and defaults', () {
    final ready = parseAsrEventLine(
      jsonEncode({
        'type': 'ready',
        'protocol': 1,
        'epoch': 2,
        'sampleRate': 16000,
        'model': 'x-asr',
        'threads': 2,
        'capture': {
          'sampleRate': 48000,
          'channels': 2,
          'direct16k': true,
        },
      }),
    );
    expect(ready, isA<AsrReadyEvent>());
    final readyEvent = ready as AsrReadyEvent;
    expect(readyEvent.epoch, 2);
    expect(readyEvent.protocol, 1);
    expect(readyEvent.captureSampleRate, 48000);
    expect(readyEvent.captureChannels, 2);
    expect(readyEvent.captureDirect16k, isTrue);

    final partial = parseAsrEventLine(
      '{"type":"partial","epoch":2,"seq":7,"sentenceId":3,"text":"你好 hello","lang":"yue"}',
    );
    expect(partial, isA<AsrPartialEvent>());
    expect((partial as AsrPartialEvent).text, '你好 hello');
    expect(partial.seq, 7);
    expect(partial.sentenceId, 3);
    expect(partial.lang, 'yue');

    final finalEvent = parseAsrEventLine(
      jsonEncode({
        'type': 'final',
        'epoch': 2,
        'seq': 8,
        'sentenceId': 3,
        'text': '第一句',
        'lang': 'invalid',
      }),
    );
    expect(finalEvent, isA<AsrFinalEvent>());
    expect((finalEvent as AsrFinalEvent).text, '第一句');
    expect(finalEvent.lang, isEmpty);

    final error = parseAsrEventLine(
      '{"type":"error","epoch":2,"code":"AUDIO_CAPTURE_LOST","message":"lost","fatal":true}',
    );
    expect(error, isA<AsrErrorEvent>());
    expect((error as AsrErrorEvent).code, 'AUDIO_CAPTURE_LOST');
    expect(error.fatal, isTrue);
  });

  test('ignores malformed lines and unknown event types', () {
    expect(parseAsrEventLine(''), isNull);
    expect(parseAsrEventLine('not json'), isNull);
    expect(parseAsrEventLine('[]'), isNull);
    expect(parseAsrEventLine('{"type":"unknown","epoch":1}'), isNull);
  });

  test('encodes optional SenseVoice start fields and parses ready backend metadata', () {
    final legacy = jsonDecode(
      encodeAsrStart(epoch: 1, pid: 42, modelDir: r'C:\m', threads: 2),
    ) as Map<String, dynamic>;
    expect(legacy.containsKey('language'), isFalse);
    expect(legacy.containsKey('preferGpu'), isFalse);
    expect(legacy.containsKey('stripPunctuation'), isFalse);
    expect(legacy.containsKey('windowIntervalMs'), isFalse);

    final sv = jsonDecode(
      encodeAsrStart(
        epoch: 2,
        pid: 42,
        modelDir: r'C:\sv',
        threads: 2,
        language: 'ja',
        preferGpu: true,
        stripPunctuation: true,
        windowIntervalMs: 500,
      ),
    ) as Map<String, dynamic>;
    expect(sv['language'], 'ja');
    expect(sv['preferGpu'], isTrue);
    expect(sv['stripPunctuation'], isTrue);
    expect(sv['windowIntervalMs'], 500);

    final ready = parseAsrEventLine(
      jsonEncode({
        'type': 'ready',
        'protocol': 1,
        'epoch': 2,
        'model': 'sensevoice-small-q8',
        'threads': 2,
        'backend': 'vulkan',
        'deviceName': 'RTX 4050 Laptop GPU',
      }),
    ) as AsrReadyEvent;
    expect(ready.backend, 'vulkan');
    expect(ready.deviceName, 'RTX 4050 Laptop GPU');
  });

  test('encodes lookahead commands and parses cue/horizon/capabilities', () {
    final start = jsonDecode(
      encodeAsrStart(
        epoch: 1,
        pid: 42,
        modelDir: r'C:\sv',
        threads: 2,
        mode: 'lookahead',
        mediaUrl: 'https://cdn.example/a.m4s',
        backupUrl: 'https://cdn2.example/a.m4s',
        libmpvPath: r'C:\app\libmpv-2.dll',
        userAgent: 'UA',
        referer: 'https://www.bilibili.com/',
        cookie: 'SESSDATA=abc',
        headers: ['Origin: https://www.bilibili.com'],
        startMs: 12000,
        lookaheadMs: 25000,
      ),
    ) as Map<String, dynamic>;
    expect(start['mode'], 'lookahead');
    expect(start['mediaUrl'], 'https://cdn.example/a.m4s');
    expect(start['backupUrl'], 'https://cdn2.example/a.m4s');
    expect(start['libmpvPath'], r'C:\app\libmpv-2.dll');
    expect(start['startMs'], 12000);
    expect(start['lookaheadMs'], 25000);
    expect(start['headers'], ['Origin: https://www.bilibili.com']);

    expect(
      jsonDecode(encodeAsrPlayback(epoch: 2, positionMs: 5000, paused: true)),
      {'type': 'playback', 'epoch': 2, 'positionMs': 5000, 'paused': true},
    );
    expect(
      jsonDecode(
        encodeAsrPlayback(
          epoch: 2,
          positionMs: 5000,
          paused: false,
          lookaheadMs: 50000,
        ),
      ),
      {
        'type': 'playback',
        'epoch': 2,
        'positionMs': 5000,
        'paused': false,
        'lookaheadMs': 50000,
      },
    );
    expect(
      jsonDecode(encodeAsrSeek(epoch: 3, positionMs: 45000)),
      {'type': 'seek', 'epoch': 3, 'positionMs': 45000},
    );

    final ready = parseAsrEventLine(
      jsonEncode({
        'type': 'ready',
        'epoch': 1,
        'mode': 'lookahead',
        'capabilities': ['lookahead'],
      }),
    ) as AsrReadyEvent;
    expect(ready.mode, 'lookahead');
    expect(ready.supportsLookahead, isTrue);

    final cue = parseAsrEventLine(
      jsonEncode({
        'type': 'cue',
        'epoch': 1,
        'seq': 3,
        'sentenceId': 2,
        'startMs': 1500,
        'endMs': 4800,
        'text': 'Hello world',
        'lang': 'en',
      }),
    ) as AsrCueEvent;
    expect(cue.startMs, 1500);
    expect(cue.endMs, 4800);
    expect(cue.text, 'Hello world');
    expect(cue.lang, 'en');

    final horizon = parseAsrEventLine(
      jsonEncode({
        'type': 'horizon',
        'epoch': 1,
        'decodedMs': 24000,
        'inferredMs': 18500,
        'eof': true,
      }),
    ) as AsrHorizonEvent;
    expect(horizon.decodedMs, 24000);
    expect(horizon.inferredMs, 18500);
    expect(horizon.eof, isTrue);

    final backend = parseAsrEventLine(
      jsonEncode({
        'type': 'backend',
        'epoch': 2,
        'backend': 'cpu',
        'deviceName': 'CPU Fallback',
      }),
    ) as AsrBackendEvent;
    expect(backend.epoch, 2);
    expect(backend.backend, 'cpu');
    expect(backend.deviceName, 'CPU Fallback');
  });

  test('parses legacy manifest without profiles and dual-profile manifest', () {
    const sha =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final base = {
      'schema': 1,
      'plugin': 'asr',
      'protocol': 1,
      'runtime': {
        'id': 'sherpa-onnx-v2.0.4-win-x64-mt-cpu',
        'version': '2.0.4-1',
        'entry': 'kirami-asr.exe',
        'archive': {
          'urls': ['https://cdn.test/cpu-rt.zip'],
          'size': 100,
          'sha256': sha,
        },
      },
      'models': {
        'zh_en': {
          'id': 'x-asr-480ms-zh-en-int8-2026-06-05',
          'version': '2026-06-05',
          'languages': ['zh', 'en'],
          'archive': {
            'urls': ['https://cdn.test/cpu-md.zip'],
            'size': 200,
            'sha256': sha,
          },
        },
      },
    };
    final legacyParsed = AsrManifest.tryParse(base);
    expect(legacyParsed, isNotNull);
    expect(legacyParsed!.profileFor(AsrProfileId.zipformerZhEnCpu), isNotNull);
    expect(
      legacyParsed.profileFor(AsrProfileId.sensevoiceMultiVulkan),
      isNull,
    );
    expect(legacyParsed.estimatedDownloadBytesFor(AsrProfileId.zipformerZhEnCpu), 300);

    final withGpu = {
      ...base,
      'profiles': {
        'sensevoice_multi_vulkan': {
          'backend': 'vulkan',
          'markerFile': 'installed_sensevoice.json',
          'installedBytes': 500,
          'runtime': {
            'id': 'sensevoice-ggml-vulkan-win-x64',
            'version': '0.1.0-1',
            'entry': 'kirami-asr-sensevoice.exe',
            'archive': {
              'urls': ['https://cdn.test/gpu-rt.zip'],
              'size': 150,
              'sha256': sha,
            },
          },
          'model': {
            'pack': 'multi',
            'id': 'sensevoice-small-q8-2026-12-21',
            'version': '2026-12-21',
            'languages': ['auto', 'zh', 'en', 'ja', 'ko', 'yue'],
            'archive': {
              'urls': ['https://cdn.test/gpu-md.zip'],
              'size': 350,
              'sha256': sha,
            },
          },
          'requiredRuntimeFiles': ['kirami-asr-sensevoice.exe'],
          'requiredModelFiles': ['sensevoice-small-q8.gguf', 'fsmn-vad.gguf'],
        },
        'future_unknown_profile': {'ignored': true},
      },
    };
    final gpuParsed = AsrManifest.tryParse(withGpu);
    expect(gpuParsed, isNotNull);
    expect(
      gpuParsed!.estimatedDownloadBytesFor(AsrProfileId.sensevoiceMultiVulkan),
      500,
    );
    expect(
      gpuParsed.estimatedDownloadBytesFor(AsrProfileId.zipformerZhEnCpu),
      300,
    );

    final badGpuUrl = {
      ...base,
      'profiles': {
        'sensevoice_multi_vulkan': {
          'runtime': {
            'id': 'sensevoice-ggml-vulkan-win-x64',
            'version': '0.1.0-1',
            'entry': 'kirami-asr-sensevoice.exe',
            'archive': {
              'urls': ['http://evil.example/rt.zip'],
              'size': 150,
              'sha256': sha,
            },
          },
          'model': {
            'pack': 'multi',
            'id': 'sensevoice-small-q8-2026-12-21',
            'version': '2026-12-21',
            'archive': {
              'urls': ['https://cdn.test/gpu-md.zip'],
              'size': 350,
              'sha256': sha,
            },
          },
        },
      },
    };
    expect(AsrManifest.tryParse(badGpuUrl), isNull);
  });
}
