import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Path, PathFillType, Rect, Size;

import 'package:archive/archive.dart';

/// Flat opcodes stored in [DanmakuMaskFrame.ops].
const int kMaskOpMove = 0;
const int kMaskOpLine = 1;
const int kMaskOpCubic = 2;
const int kMaskOpQuad = 3;
const int kMaskOpClose = 4;

/// Isolated closed contours whose bounding-box area is below this fraction of
/// the SVG viewBox are treated as potrace noise. On a real 17-segment sample
/// (4975 frames, 9186 subpaths, 180x320 viewBox) 1367 subpaths fell below
/// 0.08% (at most 4 per frame, roughly <= 9x5 px specks), while the main frame
/// and body contours cover ~1.0 and 0.15..0.25 of the viewBox and stay
/// untouched.
const double kMinIsolatedContourAreaFraction = 0.0008;

class WebmaskSegmentEntry {
  const WebmaskSegmentEntry({
    required this.timeMs,
    required this.offset,
    this.endOffset,
  });

  final int timeMs;
  final int offset;
  final int? endOffset;
}

class WebmaskHeader {
  const WebmaskHeader({
    required this.version,
    required this.reserved,
    required this.segmentCount,
  });

  final int version;
  final int reserved;
  final int segmentCount;

  static const int byteLength = 16;
  static const int indexEntryBytes = 16;

  int get indexTableByteLength => segmentCount * indexEntryBytes;
  int get indexEndOffset => byteLength + indexTableByteLength;

  static WebmaskHeader? tryParse(Uint8List bytes) {
    if (bytes.length < byteLength) return null;
    if (bytes[0] != 0x4D || // M
        bytes[1] != 0x41 || // A
        bytes[2] != 0x53 || // S
        bytes[3] != 0x4B) {
      // K
      return null;
    }
    final view = ByteData.sublistView(bytes);
    final version = view.getInt32(4, Endian.big);
    final reserved = view.getInt32(8, Endian.big);
    final segmentCount = view.getInt32(12, Endian.big);
    if (segmentCount < 0 || segmentCount > 100000) return null;
    return WebmaskHeader(
      version: version,
      reserved: reserved,
      segmentCount: segmentCount,
    );
  }
}

class _MaskPathBuffer {
  Uint8List _ops = Uint8List(32);
  int opLength = 0;
  Float32List _coords = Float32List(64);
  int coordLength = 0;

  void _ensureOps(int extra) {
    if (opLength + extra <= _ops.length) return;
    var next = _ops.length * 2;
    while (next < opLength + extra) {
      next *= 2;
    }
    final buffer = Uint8List(next);
    buffer.setRange(0, opLength, _ops);
    _ops = buffer;
  }

  void _ensureCoords(int extra) {
    if (coordLength + extra <= _coords.length) return;
    var next = _coords.length * 2;
    while (next < coordLength + extra) {
      next *= 2;
    }
    final buffer = Float32List(next);
    buffer.setRange(0, coordLength, _coords);
    _coords = buffer;
  }

  void moveTo(double x, double y) {
    _ensureOps(1);
    _ops[opLength++] = kMaskOpMove;
    _ensureCoords(2);
    _coords[coordLength++] = x;
    _coords[coordLength++] = y;
  }

  void lineTo(double x, double y) {
    _ensureOps(1);
    _ops[opLength++] = kMaskOpLine;
    _ensureCoords(2);
    _coords[coordLength++] = x;
    _coords[coordLength++] = y;
  }

  void cubicTo(double x1, double y1, double x2, double y2, double x, double y) {
    _ensureOps(1);
    _ops[opLength++] = kMaskOpCubic;
    _ensureCoords(6);
    _coords[coordLength++] = x1;
    _coords[coordLength++] = y1;
    _coords[coordLength++] = x2;
    _coords[coordLength++] = y2;
    _coords[coordLength++] = x;
    _coords[coordLength++] = y;
  }

  void quadTo(double x1, double y1, double x, double y) {
    _ensureOps(1);
    _ops[opLength++] = kMaskOpQuad;
    _ensureCoords(4);
    _coords[coordLength++] = x1;
    _coords[coordLength++] = y1;
    _coords[coordLength++] = x;
    _coords[coordLength++] = y;
  }

  void close() {
    _ensureOps(1);
    _ops[opLength++] = kMaskOpClose;
  }

  void copyRangeFrom(
    _MaskPathBuffer source,
    int opStart,
    int opEnd,
    int coordStart,
    int coordEnd,
  ) {
    final opCount = opEnd - opStart;
    if (opCount > 0) {
      _ensureOps(opCount);
      _ops.setRange(opLength, opLength + opCount, source._ops, opStart);
      opLength += opCount;
    }
    final coordCount = coordEnd - coordStart;
    if (coordCount > 0) {
      _ensureCoords(coordCount);
      _coords.setRange(
        coordLength,
        coordLength + coordCount,
        source._coords,
        coordStart,
      );
      coordLength += coordCount;
    }
  }

  Uint8List toOps() {
    final out = Uint8List(opLength);
    out.setRange(0, opLength, _ops);
    return out;
  }

  Float32List toCoords() {
    final out = Float32List(coordLength);
    out.setRange(0, coordLength, _coords);
    return out;
  }
}

class _SubpathRange {
  _SubpathRange({required this.opStart, required this.coordStart});

  final int opStart;
  final int coordStart;
  int opEnd = 0;
  int coordEnd = 0;
  double minX = double.infinity;
  double minY = double.infinity;
  double maxX = -double.infinity;
  double maxY = -double.infinity;
  bool hasPoints = false;
  bool closed = false;

  void include(double x, double y) {
    if (!hasPoints) {
      hasPoints = true;
      minX = maxX = x;
      minY = maxY = y;
      return;
    }
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }

  double get bboxArea => hasPoints ? (maxX - minX) * (maxY - minY) : 0.0;
}

/// Flat command storage decoded inside `Isolate.run` and materialized to a
/// [Path] on the UI thread.
class DanmakuMaskFrame {
  DanmakuMaskFrame({
    required this.ptsMs,
    required this.viewWidth,
    required this.viewHeight,
    required this.ops,
    required this.coords,
  });

  final int ptsMs;
  final double viewWidth;
  final double viewHeight;

  /// One of [kMaskOpMove], [kMaskOpLine], [kMaskOpCubic], [kMaskOpQuad],
  /// [kMaskOpClose]; coordinates live in [coords] in normalized SVG viewBox
  /// space `[0..viewWidth, 0..viewHeight]`.
  final Uint8List ops;
  final Float32List coords;

  Size? _cachedStageSize;
  Rect? _cachedVideoRect;
  Path? _cachedPath;

  bool get isEmpty => ops.isEmpty || viewWidth <= 0 || viewHeight <= 0;

  /// Builds (and caches on the UI thread) a Flutter [Path] representing the
  /// *allowed* (non-masked) region over [stageSize], mapping the SVG frame into
  /// [videoRect] (`BoxFit.contain`) and keeping any letterbox bars outside
  /// [videoRect] fully visible.
  Path buildStageClipPath(Size stageSize, Rect videoRect) {
    final cached = _cachedPath;
    if (cached != null &&
        _cachedStageSize == stageSize &&
        _cachedVideoRect == videoRect) {
      return cached;
    }

    final clip = Path()..fillType = PathFillType.evenOdd;
    if (videoRect.isEmpty || isEmpty) {
      clip.addRect(Rect.fromLTWH(0, 0, stageSize.width, stageSize.height));
      _cachedStageSize = stageSize;
      _cachedVideoRect = videoRect;
      _cachedPath = clip;
      return clip;
    }

    final scaleX = videoRect.width / viewWidth;
    final scaleY = videoRect.height / viewHeight;
    final tx = videoRect.left;
    final ty = videoRect.top;

    double mx(double x) => tx + x * scaleX;
    double my(double y) => ty + y * scaleY;

    var ci = 0;
    for (final op in ops) {
      switch (op) {
        case kMaskOpMove:
          clip.moveTo(mx(coords[ci]), my(coords[ci + 1]));
          ci += 2;
        case kMaskOpLine:
          clip.lineTo(mx(coords[ci]), my(coords[ci + 1]));
          ci += 2;
        case kMaskOpCubic:
          clip.cubicTo(
            mx(coords[ci]),
            my(coords[ci + 1]),
            mx(coords[ci + 2]),
            my(coords[ci + 3]),
            mx(coords[ci + 4]),
            my(coords[ci + 5]),
          );
          ci += 6;
        case kMaskOpQuad:
          clip.quadraticBezierTo(
            mx(coords[ci]),
            my(coords[ci + 1]),
            mx(coords[ci + 2]),
            my(coords[ci + 3]),
          );
          ci += 4;
        case kMaskOpClose:
          clip.close();
      }
    }

    // Keep letterbox strips outside the contained video rectangle unmasked.
    if (videoRect.left > 0.5) {
      clip.addRect(Rect.fromLTRB(0, 0, videoRect.left, stageSize.height));
    }
    if (videoRect.right < stageSize.width - 0.5) {
      clip.addRect(
        Rect.fromLTRB(videoRect.right, 0, stageSize.width, stageSize.height),
      );
    }
    if (videoRect.top > 0.5) {
      clip.addRect(
        Rect.fromLTRB(videoRect.left, 0, videoRect.right, videoRect.top),
      );
    }
    if (videoRect.bottom < stageSize.height - 0.5) {
      clip.addRect(
        Rect.fromLTRB(
          videoRect.left,
          videoRect.bottom,
          videoRect.right,
          stageSize.height,
        ),
      );
    }
    _cachedStageSize = stageSize;
    _cachedVideoRect = videoRect;
    _cachedPath = clip;
    return clip;
  }
}

/// Pure-Dart parser for Bilibili's verified `.webmask` binary format:
/// - 16-byte big-endian file header: `'MASK'`, `version`, `reserved`, `count`
/// - `count * 16`-byte big-endian index table: `(timeMs: int64, offset: int64)`
/// - Gzip-compressed segment payloads consisting of back-to-back frame records:
///   `[len: uint32 BE][ptsMs: int64 BE][utf8 'data:image/svg+xml;base64,...']`
abstract final class WebmaskParser {
  static const String svgDataUriPrefix = 'data:image/svg+xml;base64,';

  static final RegExp _whitespaceRe = RegExp(r'\s+');
  static final RegExp _viewBoxRe = RegExp(
    r'viewBox\s*=\s*"([^"]+)"',
    caseSensitive: false,
  );
  static final RegExp _widthRe = RegExp(
    r'\bwidth\s*=\s*"([0-9.]+)',
    caseSensitive: false,
  );
  static final RegExp _heightRe = RegExp(
    r'\bheight\s*=\s*"([0-9.]+)',
    caseSensitive: false,
  );
  static final RegExp _elementRe = RegExp(
    r'<\s*(/?)\s*(g|path)\b([^>]*)>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _transformAttrRe = RegExp(
    r'''(?:^|\s)transform\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );
  static final RegExp _pathDAttrRe = RegExp(
    r'''(?:^|\s)d\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _transformFnRe = RegExp(r'([a-zA-Z]+)\s*\(([^)]*)\)');

  static List<WebmaskSegmentEntry> parseIndexTable(
    Uint8List indexBytes, {
    required int segmentCount,
    int? totalFileLength,
  }) {
    final expected = segmentCount * WebmaskHeader.indexEntryBytes;
    if (indexBytes.length < expected) return const [];
    final view = ByteData.sublistView(indexBytes);
    final raw = <(int, int)>[];
    for (var i = 0; i < segmentCount; i++) {
      final pos = i * WebmaskHeader.indexEntryBytes;
      final timeMs = view.getInt64(pos, Endian.big);
      final offset = view.getInt64(pos + 8, Endian.big);
      raw.add((timeMs, offset));
    }
    final entries = <WebmaskSegmentEntry>[];
    for (var i = 0; i < raw.length; i++) {
      final (timeMs, offset) = raw[i];
      final end = i + 1 < raw.length ? raw[i + 1].$2 : totalFileLength;
      entries.add(
        WebmaskSegmentEntry(timeMs: timeMs, offset: offset, endOffset: end),
      );
    }
    return entries;
  }

  /// Decompresses and decodes one Gzip `.webmask` segment into sorted frames.
  /// Intended to run inside `Isolate.run`.
  static List<DanmakuMaskFrame> decodeSegment(Uint8List compressedSegment) {
    if (compressedSegment.length < 4) return const [];
    final Uint8List raw;
    if (compressedSegment[0] == 0x1F && compressedSegment[1] == 0x8B) {
      raw = Uint8List.fromList(GZipDecoder().decodeBytes(compressedSegment));
    } else {
      raw = compressedSegment;
    }

    final frames = <DanmakuMaskFrame>[];
    final view = ByteData.sublistView(raw);
    var pos = 0;
    while (pos + 12 <= raw.length) {
      final frameLen = view.getUint32(pos, Endian.big);
      final ptsMs = view.getInt64(pos + 4, Endian.big);
      pos += 12;
      if (frameLen == 0 || pos + frameLen > raw.length) break;
      final payload = utf8.decode(
        Uint8List.sublistView(raw, pos, pos + frameLen),
        allowMalformed: true,
      );
      pos += frameLen;
      final frame = decodeSvgDataUri(payload, ptsMs: ptsMs);
      if (frame != null) frames.add(frame);
    }
    return frames;
  }

  static DanmakuMaskFrame? decodeSvgDataUri(
    String dataUri, {
    required int ptsMs,
  }) {
    final trimmed = dataUri.trim();
    if (!trimmed.startsWith(svgDataUriPrefix)) return null;
    final b64 = trimmed
        .substring(svgDataUriPrefix.length)
        .replaceAll(_whitespaceRe, '');
    if (b64.isEmpty) return null;
    try {
      final svg = utf8.decode(base64.decode(b64), allowMalformed: true);
      return parseSvgMask(svg, ptsMs: ptsMs);
    } catch (_) {
      return null;
    }
  }

  static String _attrValue(RegExp pattern, String attrs) {
    final match = pattern.firstMatch(attrs);
    if (match == null) return '';
    return match.group(1) ?? match.group(2) ?? '';
  }

  static Float64List _identityMatrix() =>
      Float64List.fromList(const [1, 0, 0, 1, 0, 0]);

  /// Multiplies two SVG affine matrices `[a,b,c,d,e,f]`.
  static Float64List _multiplyMatrix(Float64List m1, Float64List m2) {
    final a1 = m1[0],
        b1 = m1[1],
        c1 = m1[2],
        d1 = m1[3],
        e1 = m1[4],
        f1 = m1[5];
    final a2 = m2[0],
        b2 = m2[1],
        c2 = m2[2],
        d2 = m2[3],
        e2 = m2[4],
        f2 = m2[5];
    return Float64List.fromList([
      a1 * a2 + c1 * b2,
      b1 * a2 + d1 * b2,
      a1 * c2 + c1 * d2,
      b1 * c2 + d1 * d2,
      a1 * e2 + c1 * f2 + e1,
      b1 * e2 + d1 * f2 + f1,
    ]);
  }

  static Float64List _parseTransform(String attr) {
    var result = _identityMatrix();
    for (final match in _transformFnRe.allMatches(attr)) {
      final name = match.group(1)!.toLowerCase();
      final args = _parseNumbers(match.group(2) ?? '');
      Float64List? next;
      switch (name) {
        case 'translate':
          if (args.isEmpty) break;
          final tx = args[0];
          final ty = args.length > 1 ? args[1] : 0.0;
          next = Float64List.fromList([1, 0, 0, 1, tx, ty]);
        case 'scale':
          if (args.isEmpty) break;
          final sx = args[0];
          final sy = args.length > 1 ? args[1] : sx;
          next = Float64List.fromList([sx, 0, 0, sy, 0, 0]);
        case 'matrix':
          if (args.length < 6) break;
          next = Float64List.fromList(args.sublist(0, 6));
      }
      if (next != null) result = _multiplyMatrix(result, next);
    }
    return result;
  }

  static DanmakuMaskFrame? parseSvgMask(String svg, {required int ptsMs}) {
    var viewWidth = 0.0;
    var viewHeight = 0.0;
    final vb = _viewBoxRe.firstMatch(svg)?.group(1);
    if (vb != null) {
      final nums = _parseNumbers(vb);
      if (nums.length >= 4 && nums[2] > 0 && nums[3] > 0) {
        viewWidth = nums[2];
        viewHeight = nums[3];
      }
    }
    if (viewWidth <= 0 || viewHeight <= 0) {
      viewWidth =
          double.tryParse(_widthRe.firstMatch(svg)?.group(1) ?? '') ?? 0;
      viewHeight =
          double.tryParse(_heightRe.firstMatch(svg)?.group(1) ?? '') ?? 0;
    }
    if (viewWidth <= 0 || viewHeight <= 0) return null;

    final raw = _MaskPathBuffer();
    final subpaths = <_SubpathRange>[];
    final stack = <Float64List>[_identityMatrix()];

    // Walk elements in document order so nested/multiple <g transform> blocks
    // compose correctly instead of only honoring the first transform.
    for (final match in _elementRe.allMatches(svg)) {
      final closing = match.group(1) == '/';
      final tag = match.group(2)!.toLowerCase();
      final attrs = match.group(3) ?? '';
      if (tag == 'g') {
        if (closing) {
          if (stack.length > 1) stack.removeLast();
          continue;
        }
        if (attrs.trimRight().endsWith('/')) continue;
        final transform = _attrValue(_transformAttrRe, attrs);
        final local = transform.isEmpty
            ? _identityMatrix()
            : _parseTransform(transform);
        stack.add(_multiplyMatrix(stack.last, local));
      } else {
        if (closing) continue;
        final d = _attrValue(_pathDAttrRe, attrs);
        if (d.isEmpty) continue;
        _parsePathData(d, matrix: stack.last, out: raw, subpaths: subpaths);
      }
    }
    if (raw.opLength == 0 || subpaths.isEmpty) return null;

    final svgArea = viewWidth * viewHeight;
    var maxBboxArea = 0.0;
    for (final sub in subpaths) {
      final area = sub.bboxArea;
      if (area > maxBboxArea) maxBboxArea = area;
    }
    final filtered = _MaskPathBuffer();
    var kept = 0;
    for (final sub in subpaths) {
      final area = sub.bboxArea;
      final fraction = svgArea > 0 ? area / svgArea : 0.0;
      final isTinyNoise =
          subpaths.length > 1 &&
          sub.closed &&
          fraction < kMinIsolatedContourAreaFraction &&
          area < maxBboxArea * 0.5;
      if (isTinyNoise) continue;
      filtered.copyRangeFrom(
        raw,
        sub.opStart,
        sub.opEnd,
        sub.coordStart,
        sub.coordEnd,
      );
      kept++;
    }
    if (kept == 0) return null;
    return DanmakuMaskFrame(
      ptsMs: ptsMs,
      viewWidth: viewWidth,
      viewHeight: viewHeight,
      ops: filtered.toOps(),
      coords: filtered.toCoords(),
    );
  }

  static List<double> _parseNumbers(String text) {
    final values = <double>[];
    var i = 0;
    final n = text.length;
    while (i < n) {
      while (i < n && _isSeparator(text.codeUnitAt(i))) {
        i++;
      }
      if (i >= n) break;
      final start = i;
      final parsed = _scanNumber(text, i);
      if (parsed == null) break;
      if (parsed.$2 == start) break;
      values.add(parsed.$1);
      i = parsed.$2;
    }
    return values;
  }

  static void _parsePathData(
    String d, {
    required Float64List matrix,
    required _MaskPathBuffer out,
    required List<_SubpathRange> subpaths,
  }) {
    var i = 0;
    final n = d.length;
    var cmd = '';
    var cx = 0.0;
    var cy = 0.0;
    var startX = 0.0;
    var startY = 0.0;
    var lastCtrlX = 0.0;
    var lastCtrlY = 0.0;
    var prevCmd = '';
    _SubpathRange? active;

    double tx(double x, double y) => matrix[0] * x + matrix[2] * y + matrix[4];
    double ty(double x, double y) => matrix[1] * x + matrix[3] * y + matrix[5];

    _SubpathRange ensureActive() {
      final current = active;
      if (current != null) return current;
      final created = _SubpathRange(
        opStart: out.opLength,
        coordStart: out.coordLength,
      );
      active = created;
      return created;
    }

    void finishSubpath({required bool closed}) {
      final current = active;
      if (current == null) return;
      current.opEnd = out.opLength;
      current.coordEnd = out.coordLength;
      current.closed = closed;
      subpaths.add(current);
      active = null;
    }

    void addMove(double x, double y, {required bool startNew}) {
      final px = tx(x, y);
      final py = ty(x, y);
      if (startNew) {
        finishSubpath(closed: false);
        final created = _SubpathRange(
          opStart: out.opLength,
          coordStart: out.coordLength,
        );
        active = created;
        out.moveTo(px, py);
        created.include(px, py);
      } else {
        if (active == null) {
          final created = _SubpathRange(
            opStart: out.opLength,
            coordStart: out.coordLength,
          );
          active = created;
          out.moveTo(px, py);
          created.include(px, py);
        } else {
          out.lineTo(px, py);
          active!.include(px, py);
        }
      }
    }

    void addLine(double x, double y) {
      final current = ensureActive();
      final px = tx(x, y);
      final py = ty(x, y);
      out.lineTo(px, py);
      current.include(px, py);
    }

    void addCubic(
      double ax1,
      double ay1,
      double ax2,
      double ay2,
      double ax,
      double ay,
    ) {
      final current = ensureActive();
      final x1 = tx(ax1, ay1), y1 = ty(ax1, ay1);
      final x2 = tx(ax2, ay2), y2 = ty(ax2, ay2);
      final x = tx(ax, ay), y = ty(ax, ay);
      out.cubicTo(x1, y1, x2, y2, x, y);
      current.include(x1, y1);
      current.include(x2, y2);
      current.include(x, y);
    }

    void addQuad(double ax1, double ay1, double ax, double ay) {
      final current = ensureActive();
      final x1 = tx(ax1, ay1), y1 = ty(ax1, ay1);
      final x = tx(ax, ay), y = ty(ax, ay);
      out.quadTo(x1, y1, x, y);
      current.include(x1, y1);
      current.include(x, y);
    }

    bool hasNextNumber() {
      while (i < n && _isSeparator(d.codeUnitAt(i))) {
        i++;
      }
      if (i >= n) return false;
      final ch = d.codeUnitAt(i);
      return (ch >= 0x30 && ch <= 0x39) ||
          ch == 0x2D || // -
          ch == 0x2B || // +
          ch == 0x2E; // .
    }

    double? readNum() {
      while (i < n && _isSeparator(d.codeUnitAt(i))) {
        i++;
      }
      final res = _scanNumber(d, i);
      if (res == null) return null;
      i = res.$2;
      return res.$1;
    }

    while (i < n) {
      while (i < n && _isSeparator(d.codeUnitAt(i))) {
        i++;
      }
      if (i >= n) break;
      final ch = d.codeUnitAt(i);
      if (_isAsciiLetter(ch)) {
        cmd = String.fromCharCode(ch);
        i++;
      } else if (cmd.isEmpty) {
        break;
      }

      switch (cmd) {
        case 'M':
        case 'm':
          final rel = cmd == 'm';
          var first = true;
          while (hasNextNumber()) {
            final x = readNum();
            final y = readNum();
            if (x == null || y == null) {
              finishSubpath(closed: false);
              return;
            }
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            if (first) {
              startX = cx;
              startY = cy;
              addMove(cx, cy, startNew: true);
              first = false;
            } else {
              addLine(cx, cy);
            }
          }
          prevCmd = cmd;
          cmd = rel ? 'l' : 'L';
        case 'L':
        case 'l':
          final rel = cmd == 'l';
          while (hasNextNumber()) {
            final x = readNum();
            final y = readNum();
            if (x == null || y == null) {
              finishSubpath(closed: false);
              return;
            }
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            addLine(cx, cy);
          }
          prevCmd = cmd;
        case 'H':
        case 'h':
          final rel = cmd == 'h';
          while (hasNextNumber()) {
            final x = readNum();
            if (x == null) {
              finishSubpath(closed: false);
              return;
            }
            cx = rel ? cx + x : x;
            addLine(cx, cy);
          }
          prevCmd = cmd;
        case 'V':
        case 'v':
          final rel = cmd == 'v';
          while (hasNextNumber()) {
            final y = readNum();
            if (y == null) {
              finishSubpath(closed: false);
              return;
            }
            cy = rel ? cy + y : y;
            addLine(cx, cy);
          }
          prevCmd = cmd;
        case 'C':
        case 'c':
          final rel = cmd == 'c';
          while (hasNextNumber()) {
            final x1 = readNum();
            final y1 = readNum();
            final x2 = readNum();
            final y2 = readNum();
            final x = readNum();
            final y = readNum();
            if (x1 == null ||
                y1 == null ||
                x2 == null ||
                y2 == null ||
                x == null ||
                y == null) {
              finishSubpath(closed: false);
              return;
            }
            final ax1 = rel ? cx + x1 : x1;
            final ay1 = rel ? cy + y1 : y1;
            final ax2 = rel ? cx + x2 : x2;
            final ay2 = rel ? cy + y2 : y2;
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            lastCtrlX = ax2;
            lastCtrlY = ay2;
            addCubic(ax1, ay1, ax2, ay2, cx, cy);
            prevCmd = cmd;
          }
        case 'S':
        case 's':
          final rel = cmd == 's';
          while (hasNextNumber()) {
            final x2 = readNum();
            final y2 = readNum();
            final x = readNum();
            final y = readNum();
            if (x2 == null || y2 == null || x == null || y == null) {
              finishSubpath(closed: false);
              return;
            }
            final reflected =
                prevCmd == 'C' ||
                prevCmd == 'c' ||
                prevCmd == 'S' ||
                prevCmd == 's';
            final ax1 = reflected ? 2 * cx - lastCtrlX : cx;
            final ay1 = reflected ? 2 * cy - lastCtrlY : cy;
            final ax2 = rel ? cx + x2 : x2;
            final ay2 = rel ? cy + y2 : y2;
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            lastCtrlX = ax2;
            lastCtrlY = ay2;
            addCubic(ax1, ay1, ax2, ay2, cx, cy);
            prevCmd = cmd;
          }
        case 'Q':
        case 'q':
          final rel = cmd == 'q';
          while (hasNextNumber()) {
            final x1 = readNum();
            final y1 = readNum();
            final x = readNum();
            final y = readNum();
            if (x1 == null || y1 == null || x == null || y == null) {
              finishSubpath(closed: false);
              return;
            }
            final ax1 = rel ? cx + x1 : x1;
            final ay1 = rel ? cy + y1 : y1;
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            lastCtrlX = ax1;
            lastCtrlY = ay1;
            addQuad(ax1, ay1, cx, cy);
            prevCmd = cmd;
          }
        case 'T':
        case 't':
          final rel = cmd == 't';
          while (hasNextNumber()) {
            final x = readNum();
            final y = readNum();
            if (x == null || y == null) {
              finishSubpath(closed: false);
              return;
            }
            final reflected =
                prevCmd == 'Q' ||
                prevCmd == 'q' ||
                prevCmd == 'T' ||
                prevCmd == 't';
            final ax1 = reflected ? 2 * cx - lastCtrlX : cx;
            final ay1 = reflected ? 2 * cy - lastCtrlY : cy;
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            lastCtrlX = ax1;
            lastCtrlY = ay1;
            addQuad(ax1, ay1, cx, cy);
            prevCmd = cmd;
          }
        case 'Z':
        case 'z':
          if (active != null) {
            out.close();
            finishSubpath(closed: true);
          }
          cx = startX;
          cy = startY;
          prevCmd = cmd;
          cmd = '';
        default:
          finishSubpath(closed: false);
          return;
      }
    }
    finishSubpath(closed: false);
  }

  static bool _isSeparator(int ch) =>
      ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D || ch == 0x2C;

  static bool _isAsciiLetter(int ch) =>
      (ch >= 0x41 && ch <= 0x5A) || (ch >= 0x61 && ch <= 0x7A);

  static (double, int)? _scanNumber(String s, int start) {
    var i = start;
    final n = s.length;
    if (i >= n) return null;
    if (s.codeUnitAt(i) == 0x2D || s.codeUnitAt(i) == 0x2B) i++;
    var hasDigits = false;
    while (i < n && _isDigit(s.codeUnitAt(i))) {
      hasDigits = true;
      i++;
    }
    if (i < n && s.codeUnitAt(i) == 0x2E) {
      i++;
      while (i < n && _isDigit(s.codeUnitAt(i))) {
        hasDigits = true;
        i++;
      }
    }
    if (!hasDigits) return null;
    if (i < n && (s.codeUnitAt(i) == 0x65 || s.codeUnitAt(i) == 0x45)) {
      final expStart = i;
      i++;
      if (i < n && (s.codeUnitAt(i) == 0x2D || s.codeUnitAt(i) == 0x2B)) i++;
      var expDigits = false;
      while (i < n && _isDigit(s.codeUnitAt(i))) {
        expDigits = true;
        i++;
      }
      if (!expDigits) i = expStart;
    }
    final value = double.tryParse(s.substring(start, i));
    if (value == null || !value.isFinite) return null;
    return (value, i);
  }

  static bool _isDigit(int ch) => ch >= 0x30 && ch <= 0x39;
}
