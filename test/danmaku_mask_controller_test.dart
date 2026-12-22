import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bilipure/core/player/danmaku_mask_controller.dart';
import 'package:bilipure/core/player/danmaku_mask_parser.dart';
import 'package:bilipure/models/bili_subtitle.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const String _testSvg = '''
<svg viewBox="0 0 100 100" width="100" height="100">
<g transform="translate(0,100) scale(1,-1)">
<path d="M0 0 L100 0 L100 100 L0 100 Z M30 30 L70 30 L70 70 L30 70 Z"/>
</g>
</svg>
''';

Uint8List _frameRecord(int ptsMs, String svg) {
  final uri =
      '${WebmaskParser.svgDataUriPrefix}${base64.encode(utf8.encode(svg))}';
  final payload = utf8.encode(uri);
  final out = BytesBuilder(copy: false);
  final hdr = ByteData(12)
    ..setUint32(0, payload.length, Endian.big)
    ..setInt64(4, ptsMs, Endian.big);
  out.add(hdr.buffer.asUint8List());
  out.add(payload);
  return out.toBytes();
}

Uint8List _segmentBytes(int startMs, {int frameCount = 2}) {
  final raw = BytesBuilder(copy: false);
  for (var i = 0; i < frameCount; i++) {
    raw.add(_frameRecord(startMs + i * 33, _testSvg));
  }
  return Uint8List.fromList(GZipEncoder().encode(raw.toBytes()));
}

Uint8List _buildMask(List<(int, Uint8List)> segments) {
  final indexEnd = WebmaskHeader.byteLength + segments.length * 16;
  var offset = indexEnd;
  final offsets = <int>[];
  for (final segment in segments) {
    offsets.add(offset);
    offset += segment.$2.length;
  }
  final out = BytesBuilder(copy: false);
  out.add(const [0x4D, 0x41, 0x53, 0x4B]); // MASK
  out.add(
    (ByteData(12)
          ..setInt32(0, 1, Endian.big)
          ..setInt32(4, 0, Endian.big)
          ..setInt32(8, segments.length, Endian.big))
        .buffer
        .asUint8List(),
  );
  final index = ByteData(segments.length * 16);
  for (var i = 0; i < segments.length; i++) {
    index.setInt64(i * 16, segments[i].$1, Endian.big);
    index.setInt64(i * 16 + 8, offsets[i], Endian.big);
  }
  out.add(index.buffer.asUint8List());
  for (final segment in segments) {
    out.add(segment.$2);
  }
  return out.toBytes();
}

Uint8List _twoSegmentMask() =>
    _buildMask([(0, _segmentBytes(0)), (10000, _segmentBytes(10000))]);

Uint8List _wideIndexMask() {
  final first = _segmentBytes(0);
  final segments = <(int, Uint8List)>[(0, first)];
  for (var i = 1; i < 256; i++) {
    segments.add((i * 10000, Uint8List(0)));
  }
  return _buildMask(segments);
}

String? _rangeOf(RequestOptions options) {
  for (final entry in options.headers.entries) {
    if (entry.key.toLowerCase() == 'range') return entry.value?.toString();
  }
  return null;
}

class _MaskAdapter implements HttpClientAdapter {
  _MaskAdapter(this.bytes);

  final Uint8List bytes;
  final List<RequestOptions> requests = [];
  bool ignoreRange = false;
  bool failSegments = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final range = _rangeOf(options);
    if (failSegments &&
        range != null &&
        !range.startsWith('bytes=0-') &&
        !range.startsWith('bytes=16-')) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        error: 'simulated segment failure',
      );
    }
    if (ignoreRange || range == null) {
      return _bytesResponse(bytes, 200);
    }
    final match = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range.trim());
    if (match == null) {
      return _bytesResponse(const [], 416);
    }
    var start = int.parse(match.group(1)!);
    var end = match.group(2)!.isEmpty
        ? bytes.length - 1
        : int.parse(match.group(2)!);
    if (start >= bytes.length) {
      return _bytesResponse(const [], 416);
    }
    if (end >= bytes.length) end = bytes.length - 1;
    final slice = Uint8List.sublistView(bytes, start, end + 1);
    return _bytesResponse(
      slice,
      206,
      extraHeaders: {
        'content-range': ['bytes $start-$end/${bytes.length}'],
      },
    );
  }

  ResponseBody _bytesResponse(
    List<int> data,
    int statusCode, {
    Map<String, List<String>>? extraHeaders,
  }) {
    return ResponseBody.fromBytes(
      data,
      statusCode,
      headers: {
        Headers.contentLengthHeader: ['${data.length}'],
        ...?extraHeaders,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

BiliDanmakuMaskMeta _meta({int fps = 30}) => BiliDanmakuMaskMeta(
  cid: 29190194097,
  plat: 0,
  fps: fps,
  time: 10,
  maskUrl: 'https://example.test/mask.webmask',
);

/// Two segments where segment 0 has 15 frames at 33ms spacing (0..462ms).
Uint8List _fineGrainedMask() => _buildMask([
  (0, _segmentBytes(0, frameCount: 15)),
  (10000, _segmentBytes(10000)),
]);

Dio _dioFor(_MaskAdapter adapter) {
  final dio = Dio(
    BaseOptions(responseType: ResponseType.bytes, validateStatus: (_) => true),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

Future<void> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 8),
  String? reason,
}) async {
  final watch = Stopwatch()..start();
  while (!predicate()) {
    if (watch.elapsed > timeout) {
      fail('Timed out waiting for condition: ${reason ?? predicate}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _settle() async {
  await Future<void>.delayed(const Duration(milliseconds: 40));
}

void main() {
  test(
    'single 4KB probe loads header and index in one Range request',
    () async {
      final adapter = _MaskAdapter(_twoSegmentMask());
      final controller = DanmakuMaskController(dio: _dioFor(adapter));
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      await _waitFor(
        () => controller.currentFrame.value != null,
        reason: 'initial frame',
      );

      final ranges = adapter.requests.map(_rangeOf).toList();
      expect(ranges.first, 'bytes=0-4095');
      // No fallback header/index request was issued.
      expect(ranges.where((r) => r == 'bytes=16-47'), isEmpty);
      expect(controller.status, DanmakuMaskStatus.active);
      expect(controller.currentFrame.value!.ptsMs, 0);
      // Only probe + segment 0 were fetched.
      expect(adapter.requests.length, 2);
    },
  );

  test(
    'index table beyond the 4KB probe falls back to a second Range',
    () async {
      final adapter = _MaskAdapter(_wideIndexMask());
      final controller = DanmakuMaskController(dio: _dioFor(adapter));
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      await _waitFor(
        () => controller.currentFrame.value != null,
        reason: 'initial frame after wide index',
      );

      final ranges = adapter.requests.map(_rangeOf).toList();
      expect(ranges[0], 'bytes=0-4095');
      // 256 entries => indexEndOffset = 16 + 4096 = 4112.
      expect(ranges[1], 'bytes=16-4111');
      expect(controller.status, DanmakuMaskStatus.active);
      expect(controller.currentFrame.value!.ptsMs, 0);
    },
  );

  test(
    'seek into uncached segment clears stale frame and shows loading',
    () async {
      final adapter = _MaskAdapter(_twoSegmentMask());
      final controller = DanmakuMaskController(dio: _dioFor(adapter));
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 0,
        reason: 'frame in segment 0',
      );

      controller.updatePosition(const Duration(seconds: 10));
      // Missing segment: stale frame must be dropped immediately.
      expect(controller.currentFrame.value, isNull);
      expect(controller.status, DanmakuMaskStatus.loading);

      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 10000,
        reason: 'frame in segment 1',
      );
      expect(controller.status, DanmakuMaskStatus.active);
    },
  );

  test(
    'failed segment backs off 2s/6s/15s and stops after 3 retries',
    () async {
      var nowMs = 0;
      final adapter = _MaskAdapter(_twoSegmentMask())..failSegments = true;
      final controller = DanmakuMaskController(
        dio: _dioFor(adapter),
        nowMs: () => nowMs,
      );
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      // Initial attempt (probe succeeds, segment 0 request fails).
      await _waitFor(
        () => adapter.requests.length == 2,
        reason: 'initial segment attempt',
      );
      await _settle();
      expect(adapter.requests.length, 2);

      // First cooldown: 2s.
      nowMs = 1999;
      controller.updatePosition(Duration.zero);
      await _settle();
      expect(adapter.requests.length, 2);
      nowMs = 2000;
      controller.updatePosition(Duration.zero);
      await _waitFor(
        () => adapter.requests.length == 3,
        reason: 'retry after 2s',
      );
      await _settle();

      // Second cooldown: 6s.
      nowMs = 2000 + 5999;
      controller.updatePosition(Duration.zero);
      await _settle();
      expect(adapter.requests.length, 3);
      nowMs = 2000 + 6000;
      controller.updatePosition(Duration.zero);
      await _waitFor(
        () => adapter.requests.length == 4,
        reason: 'retry after 6s',
      );
      await _settle();

      // Third cooldown: 15s.
      nowMs = 8000 + 14999;
      controller.updatePosition(Duration.zero);
      await _settle();
      expect(adapter.requests.length, 4);
      nowMs = 8000 + 15000;
      controller.updatePosition(Duration.zero);
      await _waitFor(
        () => adapter.requests.length == 5,
        reason: 'retry after 15s',
      );
      await _settle();

      // Three retries exhausted: stop retrying and report error.
      expect(controller.status, DanmakuMaskStatus.error);
      nowMs += 60000;
      controller.updatePosition(Duration.zero);
      controller.updatePosition(const Duration(milliseconds: 33));
      await _settle();
      expect(adapter.requests.length, 5);

      // Re-enabling the mask clears the exhaustion state.
      adapter.failSegments = false;
      controller.setEnabled(false);
      controller.setEnabled(true);
      await _waitFor(
        () => controller.currentFrame.value != null,
        reason: 'frame after re-enable',
      );
      expect(controller.status, DanmakuMaskStatus.active);
    },
  );

  test(
    'prediction clock advances by playback rate and clamps at 250ms',
    () async {
      var nowMs = 0;
      final adapter = _MaskAdapter(_fineGrainedMask());
      final controller = DanmakuMaskController(
        dio: _dioFor(adapter),
        nowMs: () => nowMs,
      );
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      await _waitFor(
        () =>
            controller.currentFrame.value?.ptsMs == 0 &&
            controller.status == DanmakuMaskStatus.active,
        reason: 'initial active frame',
      );

      controller.setPlaybackState(playing: true, buffering: false, rate: 2);
      nowMs = 50; // 50ms * 2x = 100ms ahead.
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 99,
        reason: '2x prediction to 100ms',
      );
      nowMs = 100; // 100ms * 2x = 200ms ahead.
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 198,
        reason: '2x prediction to 200ms',
      );
      nowMs = 1000; // 2000ms elapsed clamps to 250ms ahead.
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 231,
        reason: '250ms forward cap',
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.currentFrame.value!.ptsMs, 231);

      // Switching rate re-bases the anchor at the current predicted position.
      controller.setPlaybackState(playing: true, buffering: false, rate: 1);
      nowMs = 1100; // 100ms at 1x from rebased 250ms -> 350ms.
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 330,
        reason: '1x after rate switch',
      );
    },
  );

  test(
    'prediction clock stops on pause and buffering and resumes without jump',
    () async {
      var nowMs = 0;
      final adapter = _MaskAdapter(_fineGrainedMask());
      final controller = DanmakuMaskController(
        dio: _dioFor(adapter),
        nowMs: () => nowMs,
      );
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      await _waitFor(
        () =>
            controller.currentFrame.value?.ptsMs == 0 &&
            controller.status == DanmakuMaskStatus.active,
        reason: 'initial active frame',
      );

      controller.setPlaybackState(playing: true, buffering: false, rate: 1);
      nowMs = 100;
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 99,
        reason: '1x prediction to 100ms',
      );

      controller.setPlaybackState(playing: false, buffering: false, rate: 1);
      nowMs = 5000;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.currentFrame.value?.ptsMs, 99);

      controller.setPlaybackState(playing: true, buffering: false, rate: 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.currentFrame.value?.ptsMs, 99);
      nowMs = 5033;
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 132,
        reason: 'resume advances from frozen anchor',
      );

      controller.setPlaybackState(playing: true, buffering: true, rate: 1);
      nowMs = 9000;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.currentFrame.value?.ptsMs, 132);

      controller.setPlaybackState(playing: true, buffering: false, rate: 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.currentFrame.value?.ptsMs, 132);
      nowMs = 9033;
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 165,
        reason: 'buffering resume advances from frozen anchor',
      );
    },
  );

  test(
    'real position samples re-anchor prediction and correct drift',
    () async {
      var nowMs = 0;
      final adapter = _MaskAdapter(_fineGrainedMask());
      final controller = DanmakuMaskController(
        dio: _dioFor(adapter),
        nowMs: () => nowMs,
      );
      addTearDown(controller.dispose);

      controller.setMetadata(_meta());
      controller.setEnabled(true);
      await _waitFor(
        () =>
            controller.currentFrame.value?.ptsMs == 0 &&
            controller.status == DanmakuMaskStatus.active,
        reason: 'initial active frame',
      );

      controller.setPlaybackState(playing: true, buffering: false, rate: 1);
      nowMs = 1000;
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 231,
        reason: 'prediction capped at 250ms',
      );

      controller.updatePosition(const Duration(milliseconds: 33));
      expect(controller.currentFrame.value?.ptsMs, 33);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.currentFrame.value?.ptsMs, 33);

      nowMs = 1033;
      await _waitFor(
        () => controller.currentFrame.value?.ptsMs == 66,
        reason: 'prediction resumes from corrected anchor',
      );
    },
  );

  test('prediction interval follows metadata fps and 30Hz cap', () {
    for (final (fps, expected) in [
      (24, 42),
      (30, 34),
      (60, 34),
      (15, 67),
      (0, 34),
    ]) {
      final controller = DanmakuMaskController(dio: Dio());
      addTearDown(controller.dispose);
      controller.setMetadata(_meta(fps: fps));
      expect(controller.predictionIntervalMs, expected, reason: 'fps=$fps');
    }
  });
}
