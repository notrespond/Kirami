import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import 'app_storage.dart';
import 'image_cache.dart';

enum StorageCacheCategory {
  covers,
  webview,
  shaders,
  temp,
}

extension StorageCacheCategoryX on StorageCacheCategory {
  String get label => switch (this) {
        StorageCacheCategory.covers => '封面与头像缓存',
        StorageCacheCategory.webview => '网页与嗅探缓存',
        StorageCacheCategory.shaders => '着色器编译缓存',
        StorageCacheCategory.temp => '临时与更新包',
      };

  String get description => switch (this) {
        StorageCacheCategory.covers => '视频封面、UP 主头像及番剧海报（清理后浏览时自动重拉）',
        StorageCacheCategory.webview => '内嵌网页静态缓存，保留登录态与 Cookie',
        StorageCacheCategory.shaders => '播放器硬件着色器编译缓存（清理后首次播放重建）',
        StorageCacheCategory.temp => '应用临时文件与旧版更新安装包',
      };
}

String formatStorageBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

class StorageStats {
  const StorageStats({
    required this.coverBytes,
    this.webviewBytes = 0,
    this.shaderBytes = 0,
    required this.tempBytes,
    this.skippedEntries = 0,
  });

  final int coverBytes;
  final int webviewBytes;
  final int shaderBytes;
  final int tempBytes;
  final int skippedEntries;

  int get totalBytes => coverBytes + webviewBytes + shaderBytes + tempBytes;

  int bytesFor(StorageCacheCategory category) => switch (category) {
        StorageCacheCategory.covers => coverBytes,
        StorageCacheCategory.webview => webviewBytes,
        StorageCacheCategory.shaders => shaderBytes,
        StorageCacheCategory.temp => tempBytes,
      };
}

class StorageClearResult {
  const StorageClearResult({
    this.clearedBytes = 0,
    this.skippedLockedCount = 0,
    this.categories = const {},
  });

  final int clearedBytes;
  final int skippedLockedCount;
  final Set<StorageCacheCategory> categories;
}

class StorageService {
  StorageService({
    Future<Directory> Function(String name)? resolveAppSubdir,
    this.resolveCoverDirsForTest,
    this.resolveSystemTempDirForTest,
    this.clearImageCacheManagersForTest,
  }) : _resolveAppSubdir = resolveAppSubdir ?? AppStorage.resolveDirectory;

  static const Set<String> _webviewProtectedNames = {
    'cookies',
    'cookies-journal',
    'network',
    'local storage',
    'preferences',
    'secure preferences',
    'local state',
  };

  /// Only real Chromium/WebView2 cache directories inside `vip_webview` count
  /// toward clearable cache; runtime components (`WidevineCdm`, `Subresource
  /// Filter`), history, and profile databases stay out of the reported total.
  static const Set<String> _webviewCacheDirNames = {
    'cache',
    'code cache',
    'gpucache',
    'dawngraphitecache',
    'dawnwebgpucache',
    'graphitedawncache',
    'grshadercache',
    'shadercache',
    'cachestorage',
    'scriptcache',
    'media cache',
  };

  final Future<Directory> Function(String name) _resolveAppSubdir;
  final Future<List<Directory>> Function()? resolveCoverDirsForTest;
  final Future<Directory> Function()? resolveSystemTempDirForTest;
  final Future<void> Function()? clearImageCacheManagersForTest;

  Future<List<Directory>> _coverDirectories() async {
    if (resolveCoverDirsForTest != null) {
      return resolveCoverDirsForTest!();
    }
    return [
      await biliImageCacheDirectory(),
      await bangumiCoverCacheDirectory(),
    ];
  }

  Future<Directory> _webviewDirectory() => _resolveAppSubdir('vip_webview');

  Future<Directory> _shaderDirectory() =>
      _resolveAppSubdir('mpv_shader_cache');

  Future<List<Directory>> _tempDirectories() async {
    final sysTemp = resolveSystemTempDirForTest != null
        ? await resolveSystemTempDirForTest!()
        : Directory.systemTemp;
    return [
      await _resolveAppSubdir('temp'),
      Directory(p.join(sysTemp.path, 'KiramiUpdate')),
    ];
  }

  Future<StorageStats> stats() async {
    var skipped = 0;

    Future<int> measureAll(
      List<Directory> dirs, {
      Set<String> protectedNames = const {},
    }) async {
      var total = 0;
      for (final dir in dirs) {
        final res = await _directorySize(dir, protectedNames: protectedNames);
        total += res.bytes;
        skipped += res.skipped;
      }
      return total;
    }

    final coverDirs = await _coverDirectories();
    final webviewDir = await _webviewDirectory();
    final shaderDir = await _shaderDirectory();
    final tempDirs = await _tempDirectories();

    final results = await Future.wait([
      measureAll(coverDirs),
      _measureWebviewCache(webviewDir),
      measureAll([shaderDir]),
      measureAll(tempDirs),
    ]);

    return StorageStats(
      coverBytes: results[0],
      webviewBytes: results[1],
      shaderBytes: results[2],
      tempBytes: results[3],
      skippedEntries: skipped,
    );
  }

  Future<void> clear() async {
    await clearCategories(StorageCacheCategory.values.toSet());
  }

  Future<StorageClearResult> clearCategories(
    Set<StorageCacheCategory> categories,
  ) async {
    if (categories.isEmpty) {
      return const StorageClearResult();
    }

    var clearedBytes = 0;
    var skippedLocked = 0;

    if (categories.contains(StorageCacheCategory.covers)) {
      if (clearImageCacheManagersForTest != null) {
        await clearImageCacheManagersForTest!();
      } else {
        await Future.wait([
          biliImageCacheManager.emptyCache(),
          bangumiCoverCacheManager.emptyCache(),
        ]);
      }
      try {
        PaintingBinding.instance.imageCache
          ..clear()
          ..clearLiveImages();
      } catch (_) {
        // Pure unit tests may run without an initialized Flutter binding.
      }
      for (final dir in await _coverDirectories()) {
        final res = await _deleteDirectoryContentsBestEffort(dir);
        clearedBytes += res.clearedBytes;
        skippedLocked += res.skippedLocked;
      }
    }

    if (categories.contains(StorageCacheCategory.webview)) {
      final res = await _clearWebviewCache(await _webviewDirectory());
      clearedBytes += res.clearedBytes;
      skippedLocked += res.skippedLocked;
    }

    if (categories.contains(StorageCacheCategory.shaders)) {
      final res = await _deleteDirectoryContentsBestEffort(
        await _shaderDirectory(),
      );
      clearedBytes += res.clearedBytes;
      skippedLocked += res.skippedLocked;
    }

    if (categories.contains(StorageCacheCategory.temp)) {
      for (final dir in await _tempDirectories()) {
        final res = await _deleteDirectoryContentsBestEffort(dir);
        clearedBytes += res.clearedBytes;
        skippedLocked += res.skippedLocked;
      }
    }

    return StorageClearResult(
      clearedBytes: clearedBytes,
      skippedLockedCount: skippedLocked,
      categories: Set<StorageCacheCategory>.unmodifiable(categories),
    );
  }

  Future<({List<Directory> dirs, int skipped})> _collectWebviewCacheDirs(
    Directory root,
  ) async {
    if (!await root.exists()) return (dirs: const <Directory>[], skipped: 0);
    final matched = <Directory>[];
    var skipped = 0;
    final queue = <Directory>[root];

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      try {
        await for (final entry
            in current.list(recursive: false, followLinks: false)) {
          if (entry is! Directory) continue;
          final name = p.basename(entry.path).toLowerCase();
          if (_webviewProtectedNames.contains(name)) continue;
          if (_webviewCacheDirNames.contains(name)) {
            matched.add(entry);
          } else {
            queue.add(entry);
          }
        }
      } on FileSystemException {
        skipped++;
      }
    }
    return (dirs: matched, skipped: skipped);
  }

  Future<int> _measureWebviewCache(Directory root) async {
    final collected = await _collectWebviewCacheDirs(root);
    var total = 0;
    for (final dir in collected.dirs) {
      final res = await _directorySize(
        dir,
        protectedNames: _webviewProtectedNames,
      );
      total += res.bytes;
    }
    return total;
  }

  Future<({int clearedBytes, int skippedLocked})> _clearWebviewCache(
    Directory root,
  ) async {
    final collected = await _collectWebviewCacheDirs(root);
    var clearedBytes = 0;
    var skippedLocked = collected.skipped;
    for (final dir in collected.dirs) {
      final res = await _deleteDirectoryContentsBestEffort(
        dir,
        protectedNames: _webviewProtectedNames,
      );
      clearedBytes += res.clearedBytes;
      skippedLocked += res.skippedLocked;
    }
    return (clearedBytes: clearedBytes, skippedLocked: skippedLocked);
  }

  Future<({int bytes, int skipped})> _directorySize(
    Directory root, {
    Set<String> protectedNames = const {},
  }) async {
    if (!await root.exists()) return (bytes: 0, skipped: 0);
    var total = 0;
    var skipped = 0;
    final queue = <Directory>[root];

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      try {
        await for (final entry
            in current.list(recursive: false, followLinks: false)) {
          final name = p.basename(entry.path).toLowerCase();
          if (protectedNames.contains(name)) continue;
          if (entry is Directory) {
            queue.add(entry);
          } else if (entry is File) {
            try {
              total += await entry.length();
            } on FileSystemException {
              skipped++;
            }
          }
        }
      } on FileSystemException {
        skipped++;
      }
    }
    return (bytes: total, skipped: skipped);
  }

  Future<({int clearedBytes, int skippedLocked, bool keptProtected})>
      _deleteDirectoryContentsBestEffort(
    Directory root, {
    Set<String> protectedNames = const {},
    bool deleteSelf = false,
  }) async {
    if (!await root.exists()) {
      return (clearedBytes: 0, skippedLocked: 0, keptProtected: false);
    }

    var clearedBytes = 0;
    var skippedLocked = 0;
    var keptProtected = false;

    try {
      await for (final entry
          in root.list(recursive: false, followLinks: false)) {
        final name = p.basename(entry.path).toLowerCase();
        if (protectedNames.contains(name)) {
          keptProtected = true;
          continue;
        }
        if (entry is Directory) {
          final child = await _deleteDirectoryContentsBestEffort(
            entry,
            protectedNames: protectedNames,
            deleteSelf: true,
          );
          clearedBytes += child.clearedBytes;
          skippedLocked += child.skippedLocked;
          if (child.keptProtected) keptProtected = true;
        } else if (entry is File) {
          var size = 0;
          try {
            size = await entry.length();
          } on FileSystemException {
            // Best-effort size telemetry before deleting.
          }
          try {
            await entry.delete();
            clearedBytes += size;
          } on FileSystemException {
            skippedLocked++;
          }
        } else if (entry is Link) {
          try {
            await entry.delete();
          } on FileSystemException {
            skippedLocked++;
          }
        }
      }
    } on FileSystemException {
      skippedLocked++;
    }

    if (deleteSelf && !keptProtected && skippedLocked == 0) {
      try {
        await root.delete();
      } on FileSystemException {
        skippedLocked++;
      }
    }

    return (
      clearedBytes: clearedBytes,
      skippedLocked: skippedLocked,
      keptProtected: keptProtected,
    );
  }
}
