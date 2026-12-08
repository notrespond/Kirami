import 'dart:convert';
import 'dart:io' show GZipCodec, ZLibCodec;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:xml/xml.dart';

import '../../models/danmaku_comment.dart';

/// Decodes the legacy XML payload. Bilibili normally serves raw deflate, but
/// plain UTF-8, zlib-wrapped and gzip bodies have all been observed.
String decodeDanmakuPayload(List<int> bytes) {
  if (bytes.isEmpty) throw const FormatException('弹幕响应为空');
  final data = Uint8List.fromList(bytes);
  if (_looksLikeXml(data)) return utf8.decode(data, allowMalformed: true);

  Object? lastError;
  final attempts = <String Function()>[
    () => utf8.decode(ZLibCodec(raw: true).decode(data), allowMalformed: true),
    () => utf8.decode(ZLibCodec().decode(data), allowMalformed: true),
    () => utf8.decode(GZipCodec().decode(data), allowMalformed: true),
  ];
  for (final attempt in attempts) {
    try {
      final text = attempt();
      if (text.contains('<')) return text;
    } catch (error) {
      lastError = error;
    }
  }
  throw FormatException('无法解压弹幕数据', lastError);
}

List<DanmakuComment> parseDanmakuXml(String xml) {
  final document = XmlDocument.parse(xml);
  final comments = <DanmakuComment>[];
  for (final element in document.findAllElements('d')) {
    final raw = element.getAttribute('p');
    final text = element.innerText.trim();
    if (raw == null || raw.isEmpty || text.isEmpty) continue;
    final fields = raw.split(',');
    if (fields.length < 4) continue;
    final seconds = double.tryParse(fields[0]);
    final mode = int.tryParse(fields[1]);
    final fontSize = double.tryParse(fields[2]) ?? 25;
    final colorValue = int.tryParse(fields[3]) ?? 0xFFFFFF;
    final sentSeconds = fields.length > 4 ? int.tryParse(fields[4]) : null;
    if (seconds == null || mode == null) continue;
    final type = _modeFor(mode);
    if (type == null) continue;
    comments.add(
      DanmakuComment(
        time: Duration(milliseconds: (seconds * 1000).round()),
        mode: type,
        fontSize: fontSize,
        color: Color(0xFF000000 | (colorValue & 0xFFFFFF)),
        text: text,
        sentAt: sentSeconds == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                sentSeconds * 1000,
                isUtc: true,
              ),
        uidHash: fields.length > 6 ? fields[6] : '',
        dmid: fields.length > 7 ? fields[7] : '',
      ),
    );
  }
  comments.sort((a, b) => a.time.compareTo(b.time));
  return comments;
}

/// Parses Bilibili's protobuf `DmSegMobileReply` payload.
///
/// `DanmakuElem` is field 1; the fields used here are progress(2), mode(3),
/// fontsize(4), color(5), midHash(6), content(7), ctime(8), id(1), idStr(12).
/// Clients disagree about field 11 (weight vs pool), so it is skipped.
List<DanmakuComment> parseDanmakuSegments(List<int> bytes) {
  if (bytes.isEmpty) throw const FormatException('弹幕分段响应为空');
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final comments = <DanmakuComment>[];
  final reader = _ProtoReader(data);
  while (!reader.done) {
    final key = reader.readVarint();
    final field = key >> 3;
    final wire = key & 7;
    if (field == 1 && wire == 2) {
      final comment = _parseDanmakuElem(reader.readBytes());
      if (comment != null) comments.add(comment);
      continue;
    }
    reader.skip(wire);
  }
  comments.sort((a, b) => a.time.compareTo(b.time));
  return comments;
}

DanmakuComment? _parseDanmakuElem(Uint8List bytes) {
  var progress = 0;
  var mode = 0;
  var fontSize = 25.0;
  var color = 0xFFFFFF;
  var ctime = 0;
  var id = 0;
  var dmid = '';
  var uidHash = '';
  var text = '';
  final reader = _ProtoReader(bytes);
  while (!reader.done) {
    final key = reader.readVarint();
    final field = key >> 3;
    final wire = key & 7;
    switch (field) {
      case 1 when wire == 0:
        id = reader.readVarint();
      case 2 when wire == 0:
        progress = reader.readVarint();
      case 3 when wire == 0:
        mode = reader.readVarint();
      case 4 when wire == 0:
        fontSize = reader.readVarint().toDouble();
      case 5 when wire == 0:
        color = reader.readVarint();
      case 6 when wire == 2:
        uidHash = reader.readString();
      case 7 when wire == 2:
        text = reader.readString().trim();
      case 8 when wire == 0:
        ctime = reader.readVarint();
      case 12 when wire == 2:
        dmid = reader.readString();
      default:
        reader.skip(wire);
    }
  }
  if (text.isEmpty) return null;
  final type = _modeFor(mode);
  if (type == null) return null;
  if (dmid.isEmpty && id > 0) dmid = '$id';
  return DanmakuComment(
    time: Duration(milliseconds: progress),
    mode: type,
    fontSize: fontSize <= 0 ? 25 : fontSize,
    color: Color(0xFF000000 | (color & 0xFFFFFF)),
    text: text,
    sentAt: ctime <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ctime * 1000, isUtc: true),
    uidHash: uidHash,
    dmid: dmid,
  );
}

DanmakuCommentMode? _modeFor(int mode) => switch (mode) {
  4 => DanmakuCommentMode.bottom,
  5 => DanmakuCommentMode.top,
  >= 1 && <= 3 => DanmakuCommentMode.scroll,
  6 => DanmakuCommentMode.scroll,
  _ => null,
};

bool _looksLikeXml(Uint8List data) {
  for (final byte in data.take(16)) {
    if (byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) continue;
    return byte == 0x3C;
  }
  return false;
}

class _ProtoReader {
  _ProtoReader(this._data);

  final Uint8List _data;
  int _offset = 0;

  bool get done => _offset >= _data.length;

  int readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (_offset >= _data.length) {
        throw const FormatException('弹幕 protobuf 数据截断');
      }
      final byte = _data[_offset++];
      result |= (byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
      if (shift > 63) throw const FormatException('弹幕 protobuf varint 越界');
    }
  }

  Uint8List readBytes() {
    final length = readVarint();
    if (length < 0 || _offset + length > _data.length) {
      throw const FormatException('弹幕 protobuf 长度越界');
    }
    final value = Uint8List.sublistView(_data, _offset, _offset + length);
    _offset += length;
    return value;
  }

  String readString() => utf8.decode(readBytes(), allowMalformed: true);

  void skip(int wire) {
    switch (wire) {
      case 0:
        readVarint();
      case 1:
        _advance(8);
      case 2:
        _advance(readVarint());
      case 5:
        _advance(4);
      default:
        throw FormatException('不支持的弹幕 protobuf wire type：$wire');
    }
  }

  void _advance(int count) {
    if (count < 0 || _offset + count > _data.length) {
      throw const FormatException('弹幕 protobuf 数据截断');
    }
    _offset += count;
  }
}
