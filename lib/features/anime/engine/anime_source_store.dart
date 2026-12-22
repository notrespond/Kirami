import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/storage/app_storage.dart';
import '../models/anime_source.dart';
import 'anime_http_client.dart';

class AnimeSourceCache {
  const AnimeSourceCache({
    this.sources = const [],
    this.etag = '',
    this.updatedAt,
    this.lastCheckedAt,
  });

  final List<AnimeSource> sources;
  final String etag;
  final DateTime? updatedAt;
  final DateTime? lastCheckedAt;
}

class AnimeSourceSyncResult {
  const AnimeSourceSyncResult({
    required this.notModified,
    required this.fromFallback,
    required this.sources,
    required this.etag,
    required this.checkedAt,
    this.updatedAt,
  });

  final bool notModified;
  final bool fromFallback;
  final List<AnimeSource> sources;
  final String etag;
  final DateTime? updatedAt;
  final DateTime checkedAt;
}

class AnimeSourceSyncException implements Exception {
  const AnimeSourceSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Persistent cache, local custom sources and cloud synchronization.
///
/// Files live next to the other app data:
/// - `cached_remote_sources.json`
/// - `local_custom_sources.json`
/// - `disabled_source_ids.json`
class AnimeSourceStore {
  AnimeSourceStore({this.directory, AnimeHttpClient? client})
    : _client = client ?? AnimeHttpClient();

  final Directory? directory;
  final AnimeHttpClient _client;
  Future<void> _saveChain = Future.value();

  static const cacheFileName = 'cached_remote_sources.json';
  static const localSourcesFileName = 'local_custom_sources.json';
  static const disabledIdsFileName = 'disabled_source_ids.json';

  Future<File> _file(String name) async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, name));
  }

  Future<AnimeSourceCache> loadCache() async {
    final file = await _file(cacheFileName);
    if (!await file.exists()) return const AnimeSourceCache();
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const AnimeSourceCache();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const AnimeSourceCache();
      return AnimeSourceCache(
        sources: _parseSources(decoded['sources'], strict: false),
        etag: _text(decoded['etag']),
        updatedAt: _parseDate(decoded['updatedAt']),
        lastCheckedAt: _parseDate(decoded['lastCheckedAt']),
      );
    } catch (_) {
      // A corrupt cache must never block the source manager.
      return const AnimeSourceCache();
    }
  }

  Future<void> saveCache(AnimeSourceCache cache) => _writeJson(cacheFileName, {
    'schemaVersion': 1,
    if (cache.etag.isNotEmpty) 'etag': cache.etag,
    if (cache.updatedAt != null)
      'updatedAt': cache.updatedAt!.toIso8601String(),
    if (cache.lastCheckedAt != null)
      'lastCheckedAt': cache.lastCheckedAt!.millisecondsSinceEpoch,
    'sources': [for (final source in cache.sources) source.toJson()],
  });

  Future<List<AnimeSource>> loadLocalCustom() async {
    final file = await _file(localSourcesFileName);
    if (!await file.exists()) return const [];
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      final source = decoded is Map ? decoded['sources'] : decoded;
      return _parseSources(source, strict: false, local: true);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveLocalCustom(List<AnimeSource> sources) =>
      _writeJson(localSourcesFileName, {
        'version': 1,
        'sources': [for (final source in sources) source.toJson()],
      });

  Future<Set<String>> loadDisabledIds() async {
    final file = await _file(disabledIdsFileName);
    if (!await file.exists()) return <String>{};
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <String>{};
      final decoded = jsonDecode(raw);
      final ids = decoded is Map ? decoded['ids'] : decoded;
      if (ids is! List) return <String>{};
      return {
        for (final id in ids)
          if (id?.toString().trim().isNotEmpty == true) id.toString().trim(),
      };
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> saveDisabledIds(Set<String> ids) => _writeJson(
    disabledIdsFileName,
    {'version': 1, 'ids': ids.toList()..sort()},
  );

  /// Tries the primary endpoint, then GitHub Raw, then reports failure.
  ///
  /// The primary request carries `If-None-Match`; a 304 only refreshes
  /// [AnimeSourceCache.lastCheckedAt]. A 200 response replaces the cached
  /// source list only after structural validation succeeds.
  Future<AnimeSourceSyncResult> sync({
    required String primaryUrl,
    required String fallbackUrl,
    required AnimeSourceCache current,
  }) async {
    Object? primaryError;
    if (primaryUrl.trim().isNotEmpty) {
      try {
        return await _syncFrom(
          primaryUrl,
          etag: current.etag,
          isFallback: false,
          current: current,
        );
      } catch (error) {
        primaryError = error;
      }
    }
    if (fallbackUrl.trim().isEmpty) {
      throw AnimeSourceSyncException(
        primaryError == null ? '未配置云端源地址' : '主源：$primaryError；未配置兜底源',
      );
    }
    try {
      return await _syncFrom(
        fallbackUrl,
        etag: '',
        isFallback: true,
        current: current,
      );
    } catch (error) {
      throw AnimeSourceSyncException('主源：${primaryError ?? '未配置'}；兜底源：$error');
    }
  }

  Future<AnimeSourceSyncResult> _syncFrom(
    String url, {
    required String etag,
    required bool isFallback,
    required AnimeSourceCache current,
  }) async {
    final checkedAt = DateTime.now();
    final response = await _client.get(
      url,
      headers: {if (etag.isNotEmpty) 'If-None-Match': etag},
      timeout: Duration(seconds: isFallback ? 8 : 5),
      allowNotModified: true,
    );
    if (response.statusCode == 304) {
      await saveCache(
        AnimeSourceCache(
          sources: current.sources,
          etag: etag,
          updatedAt: current.updatedAt,
          lastCheckedAt: checkedAt,
        ),
      );
      return AnimeSourceSyncResult(
        notModified: true,
        fromFallback: isFallback,
        sources: current.sources,
        etag: etag,
        updatedAt: current.updatedAt,
        checkedAt: checkedAt,
      );
    }

    final decoded = jsonDecode(response.text);
    if (decoded is! Map) {
      throw const FormatException('源清单不是 JSON 对象');
    }
    final version = decoded['schemaVersion'];
    if (version != null && version != 1 && version.toString() != '1') {
      throw FormatException('不支持的源清单版本 $version');
    }
    final sources = _parseSources(decoded['sources'], strict: true);
    final updatedAt = _parseDate(decoded['updatedAt']);
    final newEtag = response.headers['etag'] ?? '';
    await saveCache(
      AnimeSourceCache(
        sources: sources,
        etag: newEtag,
        updatedAt: updatedAt,
        lastCheckedAt: checkedAt,
      ),
    );
    return AnimeSourceSyncResult(
      notModified: false,
      fromFallback: isFallback,
      sources: sources,
      etag: newEtag,
      updatedAt: updatedAt,
      checkedAt: checkedAt,
    );
  }

  List<AnimeSource> _parseSources(
    Object? value, {
    required bool strict,
    bool local = false,
  }) {
    if (value is! List) {
      if (strict) throw const FormatException('sources 必须是数组');
      return const [];
    }
    final sources = <AnimeSource>[];
    final seen = <String>{};
    for (final entry in value) {
      if (entry is! Map) {
        if (strict) continue;
        continue;
      }
      try {
        final source = AnimeSource.fromJson(
          Map<String, dynamic>.from(entry),
          isLocalCustom: local,
        );
        if (seen.add(source.id)) sources.add(source);
      } on FormatException {
        // One malformed source must not reject the whole list.
      }
    }
    if (strict && value.isNotEmpty && sources.isEmpty) {
      throw const FormatException('sources 中没有有效源');
    }
    return sources;
  }

  /// Accepts a single source object, an array, or `{ "sources": [...] }`.
  static List<AnimeSource> parseImport(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('不是有效的 JSON');
    }
    var source = decoded;
    if (source is Map && source['sources'] is List) {
      source = source['sources'];
    } else if (source is Map && source['source'] is Map) {
      source = source['source'];
    }
    final entries = source is List ? source : [source];
    if (entries.isEmpty) throw const FormatException('没有可导入的源');
    final sources = <AnimeSource>[];
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      if (entry is! Map) {
        throw FormatException('第 ${index + 1} 条源不是对象');
      }
      try {
        sources.add(
          AnimeSource.fromJson(
            Map<String, dynamic>.from(entry),
            isLocalCustom: true,
          ),
        );
      } on FormatException catch (error) {
        throw FormatException('第 ${index + 1} 条：${error.message}');
      }
    }
    return sources;
  }

  Future<void> _writeJson(String fileName, Map<String, dynamic> value) {
    final next = _saveChain.catchError((Object _) {}).then((_) async {
      final file = await _file(fileName);
      await AppStorage.writeFileAtomically(file, jsonEncode(value));
    });
    _saveChain = next;
    return next;
  }

  static String _text(Object? value) => value?.toString().trim() ?? '';

  static DateTime? _parseDate(Object? value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    final number = int.tryParse(text);
    if (number != null) {
      return DateTime.fromMillisecondsSinceEpoch(number);
    }
    return DateTime.tryParse(text);
  }
}
