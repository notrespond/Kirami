import 'dart:convert';

import 'package:crypto/crypto.dart';

class AnimeWatchProgress {
  const AnimeWatchProgress({
    required this.key,
    required this.title,
    required this.updatedAt,
    this.kind = 'rule',
    this.coverUrl = '',
    this.seasonId = 0,
    this.ruleId = '',
    this.ruleName = '',
    this.detailUrl = '',
    this.roadName = '',
    this.routeIndex = 0,
    this.episodeIndex = 0,
    this.episodeTitle = '',
    this.episodeNumber = 0,
    this.episodeUrl = '',
    this.positionMs = 0,
    this.durationMs = 0,
    this.completed = false,
    this.followed = false,
  });

  final String key;
  final String kind;
  final String title;
  final String coverUrl;
  final int seasonId;
  final String ruleId;
  final String ruleName;
  final String detailUrl;
  final String roadName;
  final int routeIndex;
  final int episodeIndex;
  final String episodeTitle;
  final int episodeNumber;
  final String episodeUrl;
  final int positionMs;
  final int durationMs;
  final bool completed;
  final bool followed;
  final DateTime updatedAt;

  double get progress {
    if (durationMs <= 0) return 0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  AnimeWatchProgress copyWith({
    String? kind,
    String? title,
    String? coverUrl,
    int? seasonId,
    String? ruleId,
    String? ruleName,
    String? detailUrl,
    String? roadName,
    int? routeIndex,
    int? episodeIndex,
    String? episodeTitle,
    int? episodeNumber,
    String? episodeUrl,
    int? positionMs,
    int? durationMs,
    bool? completed,
    bool? followed,
    DateTime? updatedAt,
  }) => AnimeWatchProgress(
    key: key,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    coverUrl: coverUrl ?? this.coverUrl,
    seasonId: seasonId ?? this.seasonId,
    ruleId: ruleId ?? this.ruleId,
    ruleName: ruleName ?? this.ruleName,
    detailUrl: detailUrl ?? this.detailUrl,
    roadName: roadName ?? this.roadName,
    routeIndex: routeIndex ?? this.routeIndex,
    episodeIndex: episodeIndex ?? this.episodeIndex,
    episodeTitle: episodeTitle ?? this.episodeTitle,
    episodeNumber: episodeNumber ?? this.episodeNumber,
    episodeUrl: episodeUrl ?? this.episodeUrl,
    positionMs: positionMs ?? this.positionMs,
    durationMs: durationMs ?? this.durationMs,
    completed: completed ?? this.completed,
    followed: followed ?? this.followed,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'key': key,
    'kind': kind,
    'title': title,
    'coverUrl': coverUrl,
    'seasonId': seasonId,
    'ruleId': ruleId,
    'ruleName': ruleName,
    'detailUrl': detailUrl,
    'roadName': roadName,
    'routeIndex': routeIndex,
    'episodeIndex': episodeIndex,
    'episodeTitle': episodeTitle,
    'episodeNumber': episodeNumber,
    'episodeUrl': episodeUrl,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'completed': completed,
    'followed': followed,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  factory AnimeWatchProgress.fromJson(Map<String, dynamic> json) =>
      AnimeWatchProgress(
        key: json['key']?.toString() ?? '',
        kind: json['kind']?.toString() ?? 'rule',
        title: json['title']?.toString() ?? '',
        coverUrl: json['coverUrl']?.toString() ?? '',
        seasonId: _int(json['seasonId']),
        ruleId: json['ruleId']?.toString() ?? '',
        ruleName: json['ruleName']?.toString() ?? '',
        detailUrl: json['detailUrl']?.toString() ?? '',
        roadName: json['roadName']?.toString() ?? '',
        routeIndex: _int(json['routeIndex']),
        episodeIndex: _int(json['episodeIndex']),
        episodeTitle: json['episodeTitle']?.toString() ?? '',
        episodeNumber: _int(json['episodeNumber']),
        episodeUrl: json['episodeUrl']?.toString() ?? '',
        positionMs: _int(json['positionMs']),
        durationMs: _int(json['durationMs']),
        completed: json['completed'] == true,
        followed: json['followed'] == true,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(_int(json['updatedAt'])),
      );

  static int _int(Object? value, [int fallback = 0]) => switch (value) {
    int v => v,
    num v => v.toInt(),
    String v => int.tryParse(v) ?? fallback,
    _ => fallback,
  };
}

/// Stable keys: PGC seasons use `pgc:{seasonId}`; rule results have no catalog
/// id, so the detail URL is hashed with the rule id.
String animeProgressKey({
  int seasonId = 0,
  String ruleId = '',
  String detailUrl = '',
}) {
  if (seasonId > 0) return 'pgc:$seasonId';
  final normalized = normalizeAnimeUrl(detailUrl);
  final digest = sha256.convert(utf8.encode('$ruleId|$normalized'));
  return 'rule:$ruleId:${digest.toString()}';
}

/// Canonicalizes a page URL before hashing so trailing slashes, fragments,
/// host casing and query order do not create duplicate progress keys.
String normalizeAnimeUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null) return value.trim();
  final query = Map<String, String>.from(uri.queryParameters);
  final keys = query.keys.toList()..sort();
  return Uri(
    scheme: uri.scheme.toLowerCase(),
    host: uri.host.toLowerCase(),
    port: uri.hasPort && !_isDefaultPort(uri) ? uri.port : null,
    path: uri.path.endsWith('/') && uri.path.length > 1
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path,
    queryParameters: keys.isEmpty
        ? null
        : {for (final key in keys) key: query[key]!},
  ).toString();
}

bool _isDefaultPort(Uri uri) =>
    (uri.scheme == 'http' && uri.port == 80) ||
    (uri.scheme == 'https' && uri.port == 443);
