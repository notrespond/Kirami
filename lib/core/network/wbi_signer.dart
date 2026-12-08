import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

class WbiKeys {
  const WbiKeys(this.imageKey, this.subKey);

  final String imageKey;
  final String subKey;

  factory WbiKeys.fromNavigation(Map<String, dynamic> data) {
    final images = data['wbi_img'];
    if (images is! Map) throw const FormatException('nav has no wbi_img');
    String extract(Object? value) {
      if (value is! String) {
        throw const FormatException('Invalid WBI image URL');
      }
      final uri = Uri.tryParse(value);
      if (uri == null || !uri.hasAuthority || uri.pathSegments.isEmpty) {
        throw const FormatException('Invalid WBI image URL');
      }
      final key = uri.pathSegments.last.split('.').first;
      if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(key)) {
        throw const FormatException('Invalid WBI key');
      }
      return key;
    }

    return WbiKeys(extract(images['img_url']), extract(images['sub_url']));
  }

  String get mixinKey {
    final original = imageKey + subKey;
    if (original.length != 64) {
      throw const FormatException('WBI keys must contain 64 characters');
    }
    return WbiSigner.mixinKeyEncTab
        .take(32)
        .map((index) => original[index])
        .join();
  }
}

class WbiSigner {
  WbiSigner({
    required this._loadKeys,
    DateTime Function()? now,
    this.cacheDuration = const Duration(hours: 6),
  }) : _now = now ?? DateTime.now;

  static const mixinKeyEncTab = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
    37,
    48,
    7,
    16,
    24,
    55,
    40,
    61,
    26,
    17,
    0,
    1,
    60,
    51,
    30,
    4,
    22,
    25,
    54,
    21,
    56,
    59,
    6,
    63,
    57,
    62,
    11,
    36,
    20,
    34,
    44,
    52,
  ];
  static final _forbidden = RegExp(r"[!'()*]");
  final Future<WbiKeys> Function() _loadKeys;
  final DateTime Function() _now;
  final Duration cacheDuration;
  WbiKeys? _cached;
  DateTime? _expiresAt;
  Future<WbiKeys>? _pending;

  Future<WbiKeys> getKeys() async {
    if (_cached != null && _now().isBefore(_expiresAt!)) return _cached!;
    if (_pending != null) return _pending!;
    final pending = _loadKeys();
    _pending = pending;
    try {
      final keys = await pending;
      // Validate before caching, including callers supplying keys directly.
      keys.mixinKey;
      _cached = keys;
      _expiresAt = _now().add(cacheDuration);
      return keys;
    } finally {
      _pending = null;
    }
  }

  Future<Map<String, String>> sign(Map<String, Object?> parameters) async {
    return signWithKeys(
      parameters,
      await getKeys(),
      timestamp: _now().millisecondsSinceEpoch ~/ 1000,
    );
  }

  static Map<String, String> signWithKeys(
    Map<String, Object?> parameters,
    WbiKeys keys, {
    required int timestamp,
  }) {
    final sorted = SplayTreeMap<String, String>();
    for (final entry in parameters.entries) {
      if (entry.key == 'w_rid' || entry.key == 'wts') continue;
      if (entry.value == null) continue;
      sorted[entry.key] = entry.value.toString().replaceAll(_forbidden, '');
    }
    sorted['wts'] = timestamp.toString();
    final digest = md5.convert(
      utf8.encode('${canonicalQuery(sorted)}${keys.mixinKey}'),
    );
    return {...sorted, 'w_rid': digest.toString()};
  }

  static String canonicalQuery(Map<String, String> parameters) =>
      SplayTreeMap<String, String>.of(parameters).entries
          .map(
            (e) =>
                '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
          )
          .join('&');
}
