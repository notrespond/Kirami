import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class AsrInstallException implements Exception {
  AsrInstallException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

Future<String> computeFileSha256(String path) {
  return Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

Future<void> extractAsrZipSafely(String zipPath, String targetDir) {
  return Isolate.run(() => _extractZipSync(zipPath, targetDir));
}

Future<int> computeDirectoryBytes(String path) {
  return Isolate.run(() => _directoryBytesSync(path));
}

Future<void> deleteDirectoryIsolated(String path) {
  return Isolate.run(() {
    final dir = Directory(path);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
}

int _directoryBytesSync(String path) {
  final dir = Directory(path);
  if (!dir.existsSync()) return 0;
  var total = 0;
  try {
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += entity.lengthSync();
        } on FileSystemException {
          // Skip transient files.
        }
      }
    }
  } on FileSystemException {
    return total;
  }
  return total;
}

String? _safeZipEntryPath(String rawName) {
  final normalized = rawName.replaceAll('\\', '/');
  if (normalized.isEmpty) return null;
  if (normalized.startsWith('/') || normalized.contains(':')) return null;
  final segments = normalized.split('/');
  if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) return null;
  return segments.join('/');
}

void _extractZipSync(String zipPath, String targetDir) {
  const maxTotalBytes = 1024 * 1024 * 1024;
  const maxFileBytes = 512 * 1024 * 1024;
  const maxEntries = 512;
  final bytes = File(zipPath).readAsBytesSync();
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  if (archive.length > maxEntries) {
    throw const FormatException('压缩包条目数量超过限制');
  }
  final target = Directory(targetDir);
  if (target.existsSync()) target.deleteSync(recursive: true);
  target.createSync(recursive: true);
  final targetRoot = target.absolute.path;
  var totalBytes = 0;
  for (final entry in archive) {
    if (entry.isSymbolicLink) {
      throw FormatException('压缩包包含符号链接：${entry.name}');
    }
    if (!entry.isFile) continue;
    final safe = _safeZipEntryPath(entry.name);
    if (safe == null) {
      throw FormatException('压缩包包含不安全路径：${entry.name}');
    }
    final destination = File(p.joinAll([targetRoot, ...safe.split('/')]));
    final normalizedDest = p.normalize(destination.absolute.path);
    if (!p.isWithin(targetRoot, normalizedDest)) {
      throw FormatException('压缩包路径越界：${entry.name}');
    }
    final data = entry.readBytes();
    if (data == null) {
      throw FormatException('无法读取压缩包条目：${entry.name}');
    }
    if (data.length > maxFileBytes) {
      throw const FormatException('压缩包条目超过大小限制');
    }
    totalBytes += data.length;
    if (totalBytes > maxTotalBytes) {
      throw const FormatException('压缩包解压后超过大小限制');
    }
    destination.parent.createSync(recursive: true);
    destination.writeAsBytesSync(data, flush: true);
  }
}
