import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:bilipure/core/player/danmaku_mask_parser.dart';
import 'package:bilipure/ui/widgets/danmaku_mask_clipper.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildFrameRecord(int ptsMs, String svg) {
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

void main() {
  test('parses verified MASK header, index table, and gzipped SVG frames', () {
    // Header: magic 'MASK', version=1, reserved=33554432, count=2
    final headerBytes = BytesBuilder(copy: false)
      ..add(ascii.encode('MASK'))
      ..add(
        (ByteData(12)
              ..setInt32(0, 1, Endian.big)
              ..setInt32(4, 33554432, Endian.big)
              ..setInt32(8, 2, Endian.big))
            .buffer
            .asUint8List(),
      );
    final header = WebmaskHeader.tryParse(headerBytes.toBytes());
    expect(header, isNotNull);
    expect(header!.version, 1);
    expect(header.segmentCount, 2);
    expect(header.indexEndOffset, 48);

    // Index table: (0, 48), (10000, 1000)
    final idxBuf = ByteData(32)
      ..setInt64(0, 0, Endian.big)
      ..setInt64(8, 48, Endian.big)
      ..setInt64(16, 10000, Endian.big)
      ..setInt64(24, 1000, Endian.big);
    final entries = WebmaskParser.parseIndexTable(
      idxBuf.buffer.asUint8List(),
      segmentCount: 2,
      totalFileLength: 2500,
    );
    expect(entries.length, 2);
    expect(entries[0].endOffset, 1000);
    expect(entries[1].endOffset, 2500);

    // Real potrace-style SVG: full 180x320 outer frame with a center hole cutout.
    const svg = '''
<svg version="1.0" xmlns="http://www.w3.org/2000/svg"
 width="180.000000px" height="320.000000px" viewBox="0 0 180.000000 320.000000">
<g transform="translate(0.000000,320.000000) scale(0.100000,-0.100000)" fill="#000000">
<path d="M0 0 l1800 0 0 3200 -1800 0 0 -3200z m600 1000 l600 0 0 1200 -600 0 0 -1200z"/>
</g>
</svg>
''';
    final segRaw = BytesBuilder(copy: false)
      ..add(_buildFrameRecord(0, svg))
      ..add(_buildFrameRecord(33, svg));
    final compressed = Uint8List.fromList(
      GZipEncoder().encode(segRaw.toBytes()),
    );
    final frames = WebmaskParser.decodeSegment(compressed);
    expect(frames.length, 2);
    expect(frames[0].ptsMs, 0);
    expect(frames[1].ptsMs, 33);

    // Vertical 9:16 video inside 16:9 stage (1600x900) => videoRect centered.
    const stageSize = Size(1600, 900);
    final videoRect = computeContainedVideoRect(stageSize, 1080, 1920);
    expect(videoRect.height, closeTo(900, 0.1));
    expect(videoRect.width, closeTo(506.25, 0.1));
    expect(videoRect.left, closeTo(546.875, 0.1));

    final clip = frames[0].buildStageClipPath(stageSize, videoRect);
    // Repeat calls with identical stageSize & videoRect reuse the cached Path.
    final clipCached = frames[0].buildStageClipPath(stageSize, videoRect);
    expect(identical(clip, clipCached), isTrue);
    // Changing stageSize or videoRect rebuilds a new Path.
    final clipResized = frames[0].buildStageClipPath(
      const Size(1280, 720),
      computeContainedVideoRect(const Size(1280, 720), 1080, 1920),
    );
    expect(identical(clip, clipResized), isFalse);
    // Center of person cutout should be clipped OUT (false).
    expect(clip.contains(videoRect.center), isFalse);
    // Top-left sky inside video should remain visible (true).
    expect(clip.contains(videoRect.topLeft + const Offset(20, 20)), isTrue);
    // Left black letterbox bar outside video should remain visible (true).
    expect(clip.contains(const Offset(100, 450)), isTrue);

    // Flat command storage: two closed subpaths (outer frame + center hole).
    final frame = frames[0];
    expect(frame.ops, [
      kMaskOpMove,
      kMaskOpLine,
      kMaskOpLine,
      kMaskOpLine,
      kMaskOpLine,
      kMaskOpClose,
      kMaskOpMove,
      kMaskOpLine,
      kMaskOpLine,
      kMaskOpLine,
      kMaskOpLine,
      kMaskOpClose,
    ]);
    expect(frame.coords.length, 20);
    // Transform translate(0,320) scale(0.1,-0.1) applied to the outer frame.
    expect(frame.coords.sublist(0, 10), [
      closeTo(0, 0.01),
      closeTo(320, 0.01),
      closeTo(180, 0.01),
      closeTo(320, 0.01),
      closeTo(180, 0.01),
      closeTo(0, 0.01),
      closeTo(0, 0.01),
      closeTo(0, 0.01),
      closeTo(0, 0.01),
      closeTo(320, 0.01),
    ]);
    // Relative `m` after `z` starts from the previous subpath start (0,0).
    expect(frame.coords.sublist(10, 20), [
      closeTo(60, 0.01),
      closeTo(220, 0.01),
      closeTo(120, 0.01),
      closeTo(220, 0.01),
      closeTo(120, 0.01),
      closeTo(100, 0.01),
      closeTo(60, 0.01),
      closeTo(100, 0.01),
      closeTo(60, 0.01),
      closeTo(220, 0.01),
    ]);
  });

  test('applies transforms from multiple and nested <g> blocks in order', () {
    const svg = '''
<svg viewBox="0 0 100 100" width="100" height="100">
<g transform="translate(10,20) scale(2)">
  <path d="M0 0 L10 0 L10 10 L0 10 Z"/>
</g>
<g transform="translate(50,50)">
  <g transform="scale(2)">
    <path d="M0 0 L5 0 L5 5 L0 5 Z"/>
  </g>
</g>
</svg>
''';
    final frame = WebmaskParser.parseSvgMask(svg, ptsMs: 100);
    expect(frame, isNotNull);
    // Both sibling groups must be honored; old parser only kept the first.
    expect(frame!.ops.where((op) => op == kMaskOpClose).length, 2);
    expect(frame.coords.length, 16);
    expect(frame.coords.sublist(0, 8), [
      closeTo(10, 0.01),
      closeTo(20, 0.01),
      closeTo(30, 0.01),
      closeTo(20, 0.01),
      closeTo(30, 0.01),
      closeTo(40, 0.01),
      closeTo(10, 0.01),
      closeTo(40, 0.01),
    ]);
    expect(frame.coords.sublist(8, 16), [
      closeTo(50, 0.01),
      closeTo(50, 0.01),
      closeTo(60, 0.01),
      closeTo(50, 0.01),
      closeTo(60, 0.01),
      closeTo(60, 0.01),
      closeTo(50, 0.01),
      closeTo(60, 0.01),
    ]);
    const stage = Size(100, 100);
    final clip = frame.buildStageClipPath(
      stage,
      const Rect.fromLTWH(0, 0, 100, 100),
    );
    expect(clip.contains(const Offset(20, 30)), isTrue);
    expect(clip.contains(const Offset(40, 50)), isFalse);
    expect(clip.contains(const Offset(55, 55)), isTrue);
    expect(clip.contains(const Offset(65, 65)), isFalse);
  });

  test('drops tiny isolated potrace noise while keeping frame and body', () {
    const svg = '''
<svg viewBox="0 0 100 100" width="100" height="100">
<path d="M0 0 H100 V100 H0 Z M30 30 H70 V70 H30 Z M10 10 H10.5 V10.5 H10 Z"/>
</svg>
''';
    final frame = WebmaskParser.parseSvgMask(svg, ptsMs: 0);
    expect(frame, isNotNull);
    // Outer frame (5 ops) + body cutout (5 ops); 0.5x0.5 noise is filtered.
    expect(frame!.ops.where((op) => op == kMaskOpClose).length, 2);
    expect(frame.coords.length, 16);
    final clip = frame.buildStageClipPath(
      const Size(100, 100),
      const Rect.fromLTWH(0, 0, 100, 100),
    );
    // Body cutout stays clipped out (person region).
    expect(clip.contains(const Offset(50, 50)), isFalse);
    // Where the tiny noise contour used to be, parity is now untouched.
    expect(clip.contains(const Offset(10.25, 10.25)), isTrue);
    // Large outer frame still visible.
    expect(clip.contains(const Offset(5, 5)), isTrue);
  });

  test('keeps a tiny closed contour when it is the only shape', () {
    const svg = '''
<svg viewBox="0 0 100 100" width="100" height="100">
<path d="M10 10 H11 V11 H10 Z"/>
</svg>
''';
    final frame = WebmaskParser.parseSvgMask(svg, ptsMs: 0);
    expect(frame, isNotNull);
    expect(frame!.ops.where((op) => op == kMaskOpClose).length, 1);
  });

  test('rejects invalid headers and corrupt SVG payloads safely', () {
    expect(WebmaskHeader.tryParse(Uint8List.fromList([0, 1, 2, 3])), isNull);
    expect(WebmaskParser.decodeSvgDataUri('invalid', ptsMs: 0), isNull);
    expect(
      WebmaskParser.parseSvgMask('<svg viewBox="0 0 10 10"></svg>', ptsMs: 0),
      isNull,
    );
  });
}
