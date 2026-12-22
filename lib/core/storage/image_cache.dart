import 'dart:io';

import 'package:file/file.dart' as pf;
import 'package:file/local.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;

import 'app_storage.dart';

const biliImageCacheKey = 'bilipure_images';

/// Bangumi covers use their own cache so Bilibili covers cannot evict them.
const bangumiCoverCacheKey = 'bangumi_covers';
const bangumiCoverCacheInfoFileName = 'bangumi_cover_cache_info.json';

/// Name of the fallback cache directory created under the application data
/// root resolved by [AppStorage].
const fallbackImageCacheDirectoryName = 'image_cache';

/// Delays applied between file-system retries (initial attempt + 3 retries).
@visibleForTesting
const imageCacheRetryDelays = <Duration>[
  Duration(milliseconds: 50),
  Duration(milliseconds: 150),
  Duration(milliseconds: 300),
];

Directory? _cacheRoot;
CacheManager? _cacheManager;
CacheManager? _bangumiCoverCacheManager;
Future<Directory>? _fallbackCacheDirectory;
Future<Directory>? _fallbackBangumiCacheDirectory;
HttpClient? _imageHttpClient;

/// Enables per-request cover timing logs in a diagnostic build:
/// `flutter build windows --release --dart-define=PILIPALA_IMAGE_TIMING=true`.
const _imageTimingEnabled = bool.fromEnvironment('PILIPALA_IMAGE_TIMING');
int _imageTimingLogged = 0;

/// One process-wide client for cover downloads.
///
/// flutter_cache_manager's default `HttpFileService` creates a bare
/// `HttpClient()`; a stalled DNS/IPv6 connect then has no deadline. Reusing a
/// single configured client also keeps TLS connections to the image CDN warm
/// across pages instead of re-handshaking for every first-screen batch.
HttpClient _sharedImageHttpClient() {
  final existing = _imageHttpClient;
  if (existing != null) return existing;
  final client = HttpClient()
    ..autoUncompress = true
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 16;
  _imageHttpClient = client;
  return client;
}

/// `FileService` backed by [_sharedImageHttpClient].
///
/// It mirrors flutter_cache_manager's `HttpFileService`/`HttpGetResponse`
/// contract (status, length, ETag, cache-control lifetime, file extension), so
/// existing cache entries and the cache-info JSON stay compatible.
class _SharedImageFileService extends FileService {
  _SharedImageFileService() {
    // The helper's queue is the real concurrency cap; the client's per-host
    // limit is 16 as well.
    concurrentFetches = 16;
  }

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final uri = Uri.parse(url);
    final watch = Stopwatch()..start();
    try {
      final request = await _sharedImageHttpClient().getUrl(uri);
      request.followRedirects = true;
      headers?.forEach(request.headers.set);
      final response = await request.close();
      final elapsed = watch.elapsedMilliseconds;
      if (_imageTimingEnabled && _imageTimingLogged < 200) {
        _imageTimingLogged++;
        debugPrint(
          '[image-cache] http ${response.statusCode} ${elapsed}ms '
          '${response.contentLength}B $url',
        );
      }
      return _SharedImageResponse(response, uri);
    } catch (error) {
      if (_imageTimingEnabled && _imageTimingLogged < 200) {
        _imageTimingLogged++;
        debugPrint(
          '[image-cache] http failed ${watch.elapsedMilliseconds}ms $url'
          ' ($error)',
        );
      }
      rethrow;
    }
  }
}

class _SharedImageResponse implements FileServiceResponse {
  _SharedImageResponse(this._response, this._uri)
    : _receivedAt = DateTime.now();

  final HttpClientResponse _response;
  final Uri _uri;
  final DateTime _receivedAt;

  @override
  Stream<List<int>> get content => _response;

  @override
  int? get contentLength {
    final length = _response.contentLength;
    return length < 0 ? null : length;
  }

  @override
  int get statusCode => _response.statusCode;

  @override
  String? get eTag => _response.headers.value(HttpHeaders.etagHeader);

  @override
  DateTime get validTill {
    // Without a cache-control header keep the file for a week, matching
    // flutter_cache_manager's HttpGetResponse.
    var age = const Duration(days: 7);
    final control = _response.headers.value(HttpHeaders.cacheControlHeader);
    if (control != null) {
      for (final raw in control.split(',')) {
        final setting = raw.trim().toLowerCase();
        if (setting == 'no-cache') age = Duration.zero;
        if (setting.startsWith('max-age=')) {
          final seconds = int.tryParse(setting.substring(8)) ?? 0;
          if (seconds > 0) age = Duration(seconds: seconds);
        }
      }
    }
    return _receivedAt.add(age);
  }

  @override
  String get fileExtension {
    final mime = _response.headers.contentType?.mimeType;
    final byMime = switch (mime) {
      'image/webp' => '.webp',
      'image/jpeg' => '.jpg',
      'image/png' => '.png',
      'image/gif' => '.gif',
      'image/avif' => '.avif',
      'image/svg+xml' => '.svg',
      _ => null,
    };
    if (byMime != null) return byMime;
    final path = _uri.path.toLowerCase();
    for (final suffix in const [
      '.webp',
      '.jpg',
      '.jpeg',
      '.png',
      '.gif',
      '.avif',
      '.svg',
    ]) {
      if (path.endsWith(suffix)) {
        return suffix == '.jpeg' ? '.jpg' : suffix;
      }
    }
    return '.img';
  }
}

/// Set the writable root before the first image is requested. `main` resolves
/// it through [AppStorage], which probes the application support directory and
/// falls back when Windows or security software denies it.
void configureBiliImageCache(Directory root) {
  _cacheRoot = root;
  _cacheManager = _BiliImageCacheManager.configured(root);
  _bangumiCoverCacheManager = _BangumiCoverCacheManager.configured(root);
}

bool get isBiliImageCacheConfigured => _cacheRoot != null;

/// Falls back to an application-specific cache directory for tests and any
/// code path that does not go through `main`.
///
/// The fallback never uses a bare system temp root: it lives in
/// `<application data root>/image_cache`, and [AppStorage] verifies that the
/// application data root is writable. Creating the directory is retried with
/// [imageCacheRetryDelays]; if it still fails, cache reads fail like any other
/// network/cache error and the image widgets keep their normal fallback
/// instead of blocking startup or playback.
CacheManager get biliImageCacheManager =>
    _cacheManager ??= _BiliImageCacheManager.fallback();

/// Dedicated 30-day / 2500-entry cache for `lain.bgm.tv` covers.
CacheManager get bangumiCoverCacheManager =>
    _bangumiCoverCacheManager ??= _BangumiCoverCacheManager.fallback();

/// Retries transient Windows file-system errors (access denied, sharing
/// violation, ...) with the [imageCacheRetryDelays] schedule.
@visibleForTesting
Future<T> retryImageCacheIo<T>(
  Future<T> Function() action, {
  List<Duration> delays = imageCacheRetryDelays,
}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await action();
    } on FileSystemException catch (error) {
      if (attempt >= delays.length) rethrow;
      debugPrint(
        '[image-cache] retry ${attempt + 1}/${delays.length} after $error',
      );
      await Future<void>.delayed(delays[attempt]);
    }
  }
}

/// Resolves and verifies a fallback cache directory. Exposed for tests so
/// they can inject [AppStorage] providers instead of touching the real app
/// data directory.
@visibleForTesting
Future<Directory> prepareFallbackCacheDirectory(
  String directoryName, {
  List<Future<Directory?> Function()>? providers,
}) async {
  final appRoot = await AppStorage.resolveRoot(providers: providers);
  final directory = Directory(p.join(appRoot.path, directoryName));
  await retryImageCacheIo(() async {
    await directory.create(recursive: true);
    await _verifyWritable(directory);
  });
  return directory;
}

@visibleForTesting
Future<Directory> prepareFallbackImageCacheDirectory({
  List<Future<Directory?> Function()>? providers,
}) => prepareFallbackCacheDirectory(
  fallbackImageCacheDirectoryName,
  providers: providers,
);

Future<void> _verifyWritable(Directory directory) async {
  final probe = File(
    p.join(
      directory.path,
      '.write-probe-${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  try {
    await probe.writeAsString('', flush: true);
  } finally {
    try {
      if (await probe.exists()) await probe.delete();
    } on FileSystemException catch (error) {
      // Cleanup failure must not mask the original write error; the retry
      // probe only needs a successful write.
      debugPrint('[image-cache] probe cleanup failed: $error');
    }
  }
}

Future<Directory> _resolveFallbackCacheDirectory() async {
  final cached = _fallbackCacheDirectory;
  if (cached != null) return cached;
  final future = prepareFallbackImageCacheDirectory();
  _fallbackCacheDirectory = future;
  try {
    return await future;
  } catch (_) {
    if (identical(_fallbackCacheDirectory, future)) {
      _fallbackCacheDirectory = null;
    }
    rethrow;
  }
}

Future<Directory> _resolveFallbackBangumiCacheDirectory() async {
  final cached = _fallbackBangumiCacheDirectory;
  if (cached != null) return cached;
  final future = prepareFallbackCacheDirectory(bangumiCoverCacheKey);
  _fallbackBangumiCacheDirectory = future;
  try {
    return await future;
  } catch (_) {
    if (identical(_fallbackBangumiCacheDirectory, future)) {
      _fallbackBangumiCacheDirectory = null;
    }
    rethrow;
  }
}

/// Clears cached singletons; tests that exercise both the configured and the
/// fallback path can call this between scenarios.
@visibleForTesting
void resetBiliImageCacheForTesting() {
  _cacheRoot = null;
  _cacheManager = null;
  _bangumiCoverCacheManager = null;
  _fallbackCacheDirectory = null;
  _fallbackBangumiCacheDirectory = null;
}

/// Disposes the open cache stores before tests delete their temporary root.
///
/// Windows keeps the JSON cache-index file locked until the store is closed;
/// dropping the singleton alone would leave `FileSystemEntity.delete` with
/// errno 32.
@visibleForTesting
Future<void> disposeBiliImageCachesForTesting() async {
  final bili = _cacheManager;
  final bangumi = _bangumiCoverCacheManager;
  resetBiliImageCacheForTesting();
  await bili?.dispose();
  await bangumi?.dispose();
}

abstract class _ImageCacheManager extends CacheManager with ImageCacheManager {
  _ImageCacheManager({
    required String key,
    required int maxObjects,
    required FileSystem fileSystem,
    required CacheInfoRepository repository,
  }) : super(
         Config(
           key,
           stalePeriod: const Duration(days: 30),
           maxNrOfCacheObjects: maxObjects,
           repo: repository,
           fileSystem: fileSystem,
           fileService: _SharedImageFileService(),
         ),
       );

  /// A previous run killed mid-download can leave a cache record whose file is
  /// missing or zero bytes. flutter_cache_manager trusts the JSON index, so the
  /// image would fail to decode forever with no network request ("Invalid image
  /// data"). Treat such an entry as a miss so the next read re-downloads it.
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    final FileInfo? info;
    try {
      info = await super.getFileFromCache(key, ignoreMemCache: ignoreMemCache);
    } catch (_) {
      await _discardCorruptEntry(key);
      return null;
    }
    if (info == null) return null;
    try {
      final length = await info.file.length();
      if (length > 0) return info;
    } catch (_) {
      // Missing file: same treatment as an empty one.
    }
    await _discardCorruptEntry(key);
    return null;
  }

  Future<void> _discardCorruptEntry(String key) async {
    try {
      await removeFile(key);
      debugPrint('[image-cache] dropped empty cache entry: $key');
    } catch (error) {
      debugPrint('[image-cache] failed to drop cache entry: $error');
    }
  }
}

class _BiliImageCacheManager extends _ImageCacheManager {
  _BiliImageCacheManager._({
    required FileSystem fileSystem,
    required CacheInfoRepository repository,
  }) : super(
         key: biliImageCacheKey,
         maxObjects: 2000,
         fileSystem: fileSystem,
         repository: repository,
       );

  factory _BiliImageCacheManager.configured(Directory root) {
    return _BiliImageCacheManager._(
      fileSystem: _DirectoryFileSystem(
        () async => Directory(p.join(root.path, biliImageCacheKey)),
      ),
      repository: JsonCacheInfoRepository(
        path: p.join(root.path, 'image_cache_info.json'),
      ),
    );
  }

  factory _BiliImageCacheManager.fallback() {
    return _BiliImageCacheManager._(
      fileSystem: _DirectoryFileSystem(_resolveFallbackCacheDirectory),
      repository: _LazyCacheInfoRepository(
        _resolveFallbackCacheDirectory,
        'image_cache_info.json',
      ),
    );
  }
}

class _BangumiCoverCacheManager extends _ImageCacheManager {
  _BangumiCoverCacheManager._({
    required FileSystem fileSystem,
    required CacheInfoRepository repository,
  }) : super(
         key: bangumiCoverCacheKey,
         maxObjects: 2500,
         fileSystem: fileSystem,
         repository: repository,
       );

  factory _BangumiCoverCacheManager.configured(Directory root) {
    return _BangumiCoverCacheManager._(
      fileSystem: _DirectoryFileSystem(
        () async => Directory(p.join(root.path, bangumiCoverCacheKey)),
      ),
      repository: JsonCacheInfoRepository(
        path: p.join(root.path, bangumiCoverCacheInfoFileName),
      ),
    );
  }

  factory _BangumiCoverCacheManager.fallback() {
    return _BangumiCoverCacheManager._(
      fileSystem: _DirectoryFileSystem(_resolveFallbackBangumiCacheDirectory),
      repository: _LazyCacheInfoRepository(
        _resolveFallbackBangumiCacheDirectory,
        bangumiCoverCacheInfoFileName,
      ),
    );
  }
}

/// Creates files in a directory resolved on first use, retrying the directory
/// creation. Used by the fallback manager so constructing it stays synchronous
/// and never blocks the first frame.
class _DirectoryFileSystem implements FileSystem {
  _DirectoryFileSystem(this._resolveDirectory);

  final Future<Directory> Function() _resolveDirectory;

  @override
  Future<pf.File> createFile(String name) async {
    final directory = await _resolveDirectory();
    const local = LocalFileSystem();
    final file = local.file(p.join(directory.path, name));
    await retryImageCacheIo(() async {
      await directory.create(recursive: true);
      // Probe the write permission now so an access-denied cache directory is
      // retried here instead of failing mid-download in flutter_cache_manager.
      await file.create(recursive: true);
    });
    return file;
  }
}

/// Lazily resolves [JsonCacheInfoRepository] once the fallback directory is
/// available. Metadata persistence failures are already reported and kept
/// in memory by flutter_cache_manager, so a broken directory degrades to a
/// session-only cache instead of crashing the UI.
class _LazyCacheInfoRepository extends CacheInfoRepository {
  _LazyCacheInfoRepository(this._resolveDirectory, this._fileName);

  final Future<Directory> Function() _resolveDirectory;
  final String _fileName;
  JsonCacheInfoRepository? _delegate;
  Future<JsonCacheInfoRepository>? _pending;

  Future<JsonCacheInfoRepository> _open() async {
    final existing = _delegate;
    if (existing != null) return existing;
    final pending = _pending;
    if (pending != null) return pending;
    final future = _create();
    _pending = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_pending, future)) _pending = null;
      rethrow;
    }
  }

  Future<JsonCacheInfoRepository> _create() async {
    final directory = await _resolveDirectory();
    final repository = JsonCacheInfoRepository(
      path: p.join(directory.path, _fileName),
    );
    _delegate = repository;
    return repository;
  }

  @override
  Future<bool> exists() async => (await _open()).exists();

  @override
  Future<bool> open() async => (await _open()).open();

  @override
  Future<dynamic> updateOrInsert(CacheObject cacheObject) async =>
      (await _open()).updateOrInsert(cacheObject);

  @override
  Future<CacheObject> insert(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async =>
      (await _open()).insert(cacheObject, setTouchedToNow: setTouchedToNow);

  @override
  Future<CacheObject?> get(String key) async => (await _open()).get(key);

  @override
  Future<int> delete(int id) async => (await _open()).delete(id);

  @override
  Future<int> deleteAll(Iterable<int> ids) async =>
      (await _open()).deleteAll(ids);

  @override
  Future<int> update(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async =>
      (await _open()).update(cacheObject, setTouchedToNow: setTouchedToNow);

  @override
  Future<List<CacheObject>> getAllObjects() async =>
      (await _open()).getAllObjects();

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async =>
      (await _open()).getObjectsOverCapacity(capacity);

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) async =>
      (await _open()).getOldObjects(maxAge);

  @override
  Future<bool> close() async => (await _open()).close();

  @override
  Future<void> deleteDataFile() async => (await _open()).deleteDataFile();
}

Future<Directory> biliImageCacheDirectory() async {
  final root = _cacheRoot;
  if (root != null) return Directory(p.join(root.path, biliImageCacheKey));
  return _resolveFallbackCacheDirectory();
}

Future<Directory> bangumiCoverCacheDirectory() async {
  final root = _cacheRoot;
  if (root != null) return Directory(p.join(root.path, bangumiCoverCacheKey));
  return _resolveFallbackBangumiCacheDirectory();
}
