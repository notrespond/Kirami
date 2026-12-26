import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

typedef _MoveFileExWNative = Int32 Function(
  Pointer<Uint16> lpExistingFileName,
  Pointer<Uint16> lpNewFileName,
  Uint32 dwFlags,
);
typedef _MoveFileExWDart = int Function(
  Pointer<Uint16> lpExistingFileName,
  Pointer<Uint16> lpNewFileName,
  int dwFlags,
);
typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();
typedef _GetProcessHeapNative = IntPtr Function();
typedef _GetProcessHeapDart = int Function();
typedef _HeapAllocNative = Pointer<Void> Function(
  IntPtr hHeap,
  Uint32 dwFlags,
  IntPtr dwBytes,
);
typedef _HeapAllocDart = Pointer<Void> Function(
  int hHeap,
  int dwFlags,
  int dwBytes,
);
typedef _HeapFreeNative = Int32 Function(
  IntPtr hHeap,
  Uint32 dwFlags,
  Pointer<Void> lpMem,
);
typedef _HeapFreeDart = int Function(
  int hHeap,
  int dwFlags,
  Pointer<Void> lpMem,
);

/// Resolves a directory the app can actually write to. Windows can deny the
/// path_provider company directory (for example under restricted accounts or
/// security software), so fall back to cache/temp and then the executable
/// directory. Every candidate is verified with a write/delete probe.
abstract final class AppStorage {
  static const migrationMarker = '.legacy-data-migrated-v1';
  static const renamedMigrationMarker = '.renamed-data-migrated-v1';
  static const renamedOlderMigrationMarker =
      '.renamed-legacy-data-migrated-v1';
  static const dataDirMigrationMarker = '.kirami-data-dir-migrated-v1';
  static const dataDirName = 'KiramiData';
  static const legacyDataDirName = 'BiliPureData';
  static const _olderProductName = 'BiliPure';
  static const _legacyProductName = 'PiliPala';
  static const _productName = 'Kirami';
  static const _retryDelays = [
    Duration(milliseconds: 60),
    Duration(milliseconds: 180),
    Duration(milliseconds: 400),
  ];

  static Future<Directory>? _rootFuture;
  static int _atomicWriteSeq = 0;

  /// Single-flight entry for the application data directory.
  ///
  /// Stores and the settings controller can call this concurrently during
  /// startup; the first future is shared, so only one candidate directory is
  /// created/probed. A failed future is not cached.
  static Future<Directory> ensurePiliPalaDataDir() => resolveRoot();

  static Future<Directory> resolveRoot({
    List<Future<Directory?> Function()>? providers,
  }) {
    if (providers != null) return _resolveRoot(providers);
    return _rootFuture ??= _cachedRoot();
  }

  static Future<Directory> _cachedRoot() async {
    try {
      return await _resolveRoot(null);
    } catch (_) {
      _rootFuture = null;
      rethrow;
    }
  }

  /// Clears the cached root; tests that simulate different storage providers
  /// can call this between scenarios.
  @visibleForTesting
  static void resetRootCache() => _rootFuture = null;

  /// Retries Windows transient file-system errors (access denied / sharing
  /// violation). Other errors are rethrown immediately.
  static Future<T> retryFileSystem<T>(Future<T> Function() action) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await action();
      } on FileSystemException catch (error) {
        final code = error.osError?.errorCode;
        if (attempt >= _retryDelays.length || (code != 5 && code != 32)) {
          rethrow;
        }
        await Future<void>.delayed(_retryDelays[attempt]);
      }
    }
  }

  static void _replaceFileAtomicallySync(String tempPath, String targetPath) {
    if (!Platform.isWindows) {
      File(tempPath).renameSync(targetPath);
      return;
    }
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final moveFileEx = kernel32
        .lookupFunction<_MoveFileExWNative, _MoveFileExWDart>('MoveFileExW');
    final getLastError = kernel32
        .lookupFunction<_GetLastErrorNative, _GetLastErrorDart>('GetLastError');
    final getProcessHeap = kernel32
        .lookupFunction<_GetProcessHeapNative, _GetProcessHeapDart>(
          'GetProcessHeap',
        );
    final heapAlloc = kernel32.lookupFunction<_HeapAllocNative, _HeapAllocDart>(
      'HeapAlloc',
    );
    final heapFree = kernel32.lookupFunction<_HeapFreeNative, _HeapFreeDart>(
      'HeapFree',
    );
    final heap = getProcessHeap();
    if (heap == 0) {
      throw FileSystemException(
        '无法获取进程堆',
        targetPath,
        const OSError('GetProcessHeap failed', 0),
      );
    }
    Pointer<Uint16> allocUtf16(String value) {
      final units = value.codeUnits;
      final ptr = heapAlloc(heap, 0, (units.length + 1) * 2).cast<Uint16>();
      if (ptr == nullptr) {
        throw FileSystemException(
          '分配路径缓冲区失败',
          targetPath,
          const OSError('HeapAlloc failed', 0),
        );
      }
      final list = ptr.asTypedList(units.length + 1);
      list.setRange(0, units.length, units);
      list[units.length] = 0;
      return ptr;
    }

    final src = allocUtf16(tempPath);
    final dst = allocUtf16(targetPath);
    try {
      // MOVEFILE_REPLACE_EXISTING (0x1) | MOVEFILE_WRITE_THROUGH (0x8)
      final ok = moveFileEx(src, dst, 0x1 | 0x8);
      if (ok == 0) {
        final code = getLastError();
        throw FileSystemException(
          '原子替换文件失败',
          targetPath,
          OSError('MoveFileExW failed', code),
        );
      }
    } finally {
      heapFree(heap, 0, src.cast<Void>());
      heapFree(heap, 0, dst.cast<Void>());
    }
  }

  /// Atomically replaces [target] with [temp] on the same volume without
  /// pre-deleting [target].
  static Future<void> replaceFileAtomically(File temp, File target) async {
    await retryFileSystem(() async {
      _replaceFileAtomicallySync(temp.path, target.path);
    });
  }

  /// Writes [bytes] to a unique temp file and atomically replaces [file]
  /// without pre-deleting the existing target.
  static Future<void> writeBytesAtomically(File file, List<int> bytes) async {
    final seq = ++_atomicWriteSeq;
    final temp = File('${file.path}.$pid.$seq.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await replaceFileAtomically(temp, file);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<void> writeFileAtomically(File file, String contents) async {
    final seq = ++_atomicWriteSeq;
    final temp = File('${file.path}.$pid.$seq.tmp');
    try {
      await temp.writeAsString(contents, flush: true);
      await replaceFileAtomically(temp, file);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<Directory> _resolveRoot(
    List<Future<Directory?> Function()>? providers,
  ) async {
    final candidates =
        providers ??
        <Future<Directory?> Function()>[
          getApplicationSupportDirectory,
          getApplicationCacheDirectory,
          getTemporaryDirectory,
          () async => Directory(
            p.join(p.dirname(Platform.resolvedExecutable), dataDirName),
          ),
          () async {
            final cache = await getApplicationCacheDirectory();
            return Directory(p.join(cache.path, 'pilipala_fallback'));
          },
        ];
    final failures = <String>[];
    for (var index = 0; index < candidates.length; index++) {
      final provider = candidates[index];
      final watch = Stopwatch()..start();
      try {
        final root = await provider();
        if (root == null) continue;
        await _prepareRoot(root);
        if (index == candidates.length - 1) {
          debugPrint('[storage] using fallback data root: ${root.path}');
        }
        debugPrint(
          '[storage] candidate ${index + 1}/${candidates.length} '
          '${root.path} ok ${watch.elapsedMilliseconds}ms',
        );
        return root;
      } catch (error) {
        debugPrint(
          '[storage] candidate ${index + 1}/${candidates.length} '
          'failed ${watch.elapsedMilliseconds}ms: $error',
        );
        failures.add('$error');
      }
    }
    throw FileSystemException(
      '无法创建可写的本地数据目录，请检查用户目录权限。${failures.isEmpty ? '' : '（${failures.first}）'}',
    );
  }

  static Future<Directory> resolveDirectory(
    String name, {
    List<Future<Directory?> Function()>? providers,
  }) async {
    final root = await resolveRoot(providers: providers);
    final directory = Directory(p.join(root.path, name));
    if (!await directory.exists()) {
      await retryFileSystem(() => directory.create(recursive: true));
    }
    return directory;
  }

  static Future<void> _prepareRoot(Directory root) async {
    if (!await root.exists()) {
      await retryFileSystem(() => root.create(recursive: true));
    }
    final probe = File(
      p.join(
        root.path,
        '.write-probe-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    // Retry only sharing violations (errno 32) here. Access denied (errno 5)
    // on a brand-new probe file is an ACL/policy decision, not transient; the
    // old 3-retry schedule cost ~640 ms on every launch when %TEMP% was
    // locked down, delaying the window for no benefit.
    for (var attempt = 0; ; attempt++) {
      try {
        await probe.writeAsString('');
        await probe.delete();
        return;
      } on FileSystemException catch (error) {
        final code = error.osError?.errorCode;
        if (code != 32 || attempt >= _retryDelays.length) rethrow;
        await Future<void>.delayed(_retryDelays[attempt]);
      }
    }
  }

  /// Synchronously migrates the legacy exe-adjacent data directory and the
  /// legacy roaming product folders. Runs before any database, settings or
  /// WebView2 initialization so every reader sees the renamed root.
  ///
  /// `BiliPureData` -> `KiramiData` prefers an atomic rename. If Windows denies
  /// the rename (locked files), it copies everything that is not locked, keeps
  /// the legacy directory, and retries missing files on the next launch.
  static void migrateLegacyDataDirIfNeeded() {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    try {
      migrateDataDirectorySync(
        Directory(p.join(exeDir, legacyDataDirName)),
        Directory(p.join(exeDir, dataDirName)),
      );
    } catch (error) {
      debugPrint('[storage] exe-adjacent data migration failed: $error');
    }

    if (!Platform.isWindows) return;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return;
    final companyDir = Directory(p.join(appData, 'com.bilipure'));
    final target = Directory(p.join(companyDir.path, _productName));
    try {
      if (_directoryHasEntriesSync(target)) return;
    } catch (error) {
      debugPrint('[storage] roaming data probe failed: $error');
      return;
    }
    for (final name in const [_legacyProductName, _olderProductName]) {
      final legacy = Directory(p.join(companyDir.path, name));
      try {
        if (!_directoryHasEntriesSync(legacy)) continue;
      } catch (error) {
        debugPrint('[storage] legacy roaming data probe failed $name: $error');
        continue;
      }
      migrateDataDirectorySync(legacy, target);
      break;
    }
  }

  /// Renames (or copies) one data directory. Exposed for migration tests.
  @visibleForTesting
  static bool migrateDataDirectorySync(
    Directory legacy,
    Directory target, {
    String markerName = dataDirMigrationMarker,
  }) {
    try {
      if (!legacy.existsSync()) return _directoryHasEntriesSync(target);
      if (!_directoryHasEntriesSync(legacy)) return target.existsSync();
      final marker = File(p.join(target.path, markerName));
      final targetHasEntries = _directoryHasEntriesSync(target);
      if (targetHasEntries && marker.existsSync()) return true;
      if (!targetHasEntries) {
        if (target.existsSync()) {
          // An empty target blocks rename on Windows; remove it first.
          // Non-recursive so a late write can never be deleted here.
          try {
            target.deleteSync();
          } catch (error) {
            debugPrint(
              '[storage] could not remove empty target ${target.path}: $error',
            );
          }
        }
        try {
          legacy.renameSync(target.path);
          _writeMigrationMarker(target, markerName);
          debugPrint(
            '[storage] migrated ${legacy.path} -> ${target.path} by rename',
          );
          return true;
        } catch (error) {
          debugPrint(
            '[storage] rename ${legacy.path} -> ${target.path} failed, '
            'copying: $error',
          );
        }
      }
      final complete = _copyMissingSync(legacy, target);
      if (complete) {
        _writeMigrationMarker(target, markerName);
        debugPrint(
          '[storage] migrated ${legacy.path} -> ${target.path} by copy',
        );
      } else {
        debugPrint(
          '[storage] copied ${legacy.path} -> ${target.path} with locked '
          'files; legacy directory kept for the next launch',
        );
      }
      return complete;
    } catch (error) {
      debugPrint(
        '[storage] data directory migration failed ${legacy.path}: $error',
      );
      return false;
    }
  }

  static bool _directoryHasEntriesSync(Directory directory) {
    if (!directory.existsSync()) return false;
    try {
      return directory.listSync().isNotEmpty;
    } on FileSystemException {
      return false;
    }
  }

  static bool _copyMissingSync(Directory source, Directory target) {
    var complete = true;
    try {
      if (!target.existsSync()) target.createSync(recursive: true);
      for (final entity in source.listSync()) {
        final destination = p.join(target.path, p.basename(entity.path));
        if (entity is Directory) {
          if (!_copyMissingSync(entity, Directory(destination))) {
            complete = false;
          }
        } else if (entity is File) {
          final file = File(destination);
          if (file.existsSync()) continue;
          try {
            file.parent.createSync(recursive: true);
            entity.copySync(destination);
          } catch (error) {
            complete = false;
            debugPrint('[storage] could not copy ${entity.path}: $error');
          }
        }
      }
    } catch (error) {
      complete = false;
      debugPrint('[storage] could not enumerate ${source.path}: $error');
    }
    return complete;
  }

  static void _writeMigrationMarker(Directory directory, String markerName) {
    try {
      if (!directory.existsSync()) directory.createSync(recursive: true);
      File(p.join(directory.path, markerName)).writeAsStringSync(
        'migrated ${DateTime.now().toIso8601String()}',
        flush: true,
      );
    } catch (error) {
      debugPrint(
        '[storage] could not write migration marker ${directory.path}: $error',
      );
    }
  }

  /// One-time migration from the executable-directory fallback used by older
  /// builds. Windows can switch the preferred root (for example when
  /// `%APPDATA%` becomes writable later), which otherwise strands a valid
  /// login and all settings in the old folder.
  static Future<void> migrateLegacyData(
    Directory root, {
    Directory? legacyDirectory,
    String markerName = migrationMarker,
  }) async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = <Directory>[
      if (legacyDirectory != null)
        legacyDirectory
      else ...[
        Directory(p.join(exeDir, dataDirName)),
        Directory(p.join(exeDir, legacyDataDirName)),
      ],
    ];
    final seen = <String>{};
    final legacies = <Directory>[];
    for (final legacy in candidates) {
      final normalized = p.normalize(legacy.path);
      if (p.equals(p.normalize(root.path), normalized)) continue;
      if (!seen.add(normalized)) continue;
      if (!await legacy.exists()) continue;
      legacies.add(legacy);
    }
    if (legacies.isEmpty) return;
    final marker = File(p.join(root.path, markerName));
    if (await marker.exists()) return;

    var migrated = false;
    final currentCookies = Directory(p.join(root.path, 'cookies'));
    for (final legacy in legacies) {
      final legacyCookies = Directory(p.join(legacy.path, 'cookies'));
      if (await legacyCookies.exists()) {
        final currentHasSession = await _hasSessionCookies(currentCookies);
        final legacyHasSession = await _hasSessionCookies(legacyCookies);
        // Keep a newer current login; only move the legacy jar when the current
        // jar is absent or anonymous.
        if ((!currentHasSession && legacyHasSession) ||
            !await currentCookies.exists()) {
          await _copyDirectory(legacyCookies, currentCookies);
          migrated = true;
        }
      }

      for (final name in const [
        'account_profile.json',
        'settings.json',
        'history.json',
        'downloads.json',
        'anime_rules.json',
        'anime_progress.json',
      ]) {
        final source = File(p.join(legacy.path, name));
        final target = File(p.join(root.path, name));
        if (await source.exists() && !await target.exists()) {
          await Directory(p.dirname(target.path)).create(recursive: true);
          await source.copy(target.path);
          migrated = true;
        }
      }

      final legacyVip = Directory(p.join(legacy.path, 'vip_webview'));
      final currentVip = Directory(p.join(root.path, 'vip_webview'));
      if (await legacyVip.exists() && !await currentVip.exists()) {
        await _copyDirectory(legacyVip, currentVip);
        migrated = true;
      }
    }

    if (migrated) {
      await marker.writeAsString(
        'migrated ${DateTime.now().toIso8601String()}',
        flush: true,
      );
    }
  }

  /// One-time migration after the product rename changed the path_provider
  /// folder from `%APPDATA%\\<company>\\PiliPala` (and the older `BiliPure`)
  /// to `%APPDATA%\\<company>\\Kirami`. Copy-only and idempotent; the old
  /// folder is left in place so rolling back to the previous build stays safe.
  static Future<void> migrateRenamedAppData(Directory root) async {
    if (!p.equals(p.basename(root.path), _productName)) return;
    final parent = p.dirname(root.path);
    await migrateLegacyData(
      root,
      legacyDirectory: Directory(p.join(parent, _legacyProductName)),
      markerName: renamedMigrationMarker,
    );
    await migrateLegacyData(
      root,
      legacyDirectory: Directory(p.join(parent, _olderProductName)),
      markerName: renamedOlderMigrationMarker,
    );
  }

  static Future<bool> _hasSessionCookies(Directory directory) async {
    if (!await directory.exists()) return false;
    await for (final entity in directory.list(recursive: true)) {
      if (entity is! File || p.basename(entity.path) != '.domains') continue;
      try {
        final text = await entity.readAsString();
        if (RegExp(r'"SESSDATA"\s*:\s*"[^"]+').hasMatch(text)) return true;
      } catch (_) {
        // A partially written jar should not block migration.
      }
    }
    return false;
  }

  static Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(recursive: true)) {
      final relative = p.relative(entity.path, from: source.path);
      final destination = p.join(target.path, relative);
      if (entity is Directory) {
        await Directory(destination).create(recursive: true);
      } else if (entity is File) {
        await Directory(p.dirname(destination)).create(recursive: true);
        await entity.copy(destination);
      }
    }
  }
}
