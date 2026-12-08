import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import '../../ui/widgets/bili_network_image.dart';
import '../constants/api_constants.dart';
import '../storage/image_cache.dart';

typedef ImageBytesLoader = Future<Uint8List> Function(String normalizedUrl);
typedef SavePathPicker =
    Future<String?> Function(String suggestedName, String extension);
typedef BytesFileWriter = Future<void> Function(String path, Uint8List bytes);

/// Downloads (or reads from [biliImageCacheManager]) the full-resolution image
/// at [rawUrl] and writes it to a user-chosen file path.
///
/// Returns the saved file path, or `null` if the user cancelled the save
/// dialog. Throws on network or disk errors.
Future<String?> saveCommentImage(
  String rawUrl, {
  ImageBytesLoader? loadBytes,
  SavePathPicker? pickSavePath,
  BytesFileWriter? writeFile,
}) async {
  final normalized = biliImageUrl(rawUrl, preset: BiliImagePreset.original);
  if (normalized.isEmpty) {
    throw const FormatException('图片地址为空');
  }

  final bytes = await (loadBytes ?? _defaultLoadBytes)(normalized);
  if (bytes.isEmpty) {
    throw const FormatException('图片数据为空');
  }

  final ext = inferImageExtension(normalized, bytes);
  final suggestedName = buildSuggestedImageFileName(normalized, ext);
  final picked = await (pickSavePath ?? _defaultPickSavePath)(
    suggestedName,
    ext,
  );
  if (picked == null || picked.trim().isEmpty) return null;

  final targetPath = ensureImageExtension(picked.trim(), ext);
  await (writeFile ?? _defaultWriteFile)(targetPath, bytes);
  return targetPath;
}

Future<Uint8List> _defaultLoadBytes(String url) async {
  final file = await biliImageCacheManager.getSingleFile(
    url,
    headers: ApiConstants.imageHeaders,
  );
  return file.readAsBytes();
}

Future<String?> _defaultPickSavePath(String suggestedName, String ext) async {
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    confirmButtonText: '保存图片',
    acceptedTypeGroups: [
      XTypeGroup(
        label: '图片文件',
        extensions: [
          ext,
          for (final candidate in const ['jpg', 'jpeg', 'png', 'webp', 'gif'])
            if (candidate != ext) candidate,
        ],
      ),
    ],
  );
  return location?.path;
}

Future<void> _defaultWriteFile(String path, Uint8List bytes) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes, flush: true);
}

String inferImageExtension(String url, [Uint8List? bytes]) {
  if (bytes != null && bytes.length >= 12) {
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
      return 'gif';
    }
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
  }
  final segment = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '';
  final rawExt = p.extension(segment).toLowerCase().replaceFirst('.', '');
  return switch (rawExt) {
    'png' || 'jpg' || 'jpeg' || 'webp' || 'gif' => rawExt,
    _ => 'jpg',
  };
}

String buildSuggestedImageFileName(String url, String extension) {
  final segment = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '';
  final stem = p
      .basenameWithoutExtension(segment)
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .trim();
  final safeStem = stem.isEmpty
      ? 'kirami_comment_${DateTime.now().millisecondsSinceEpoch}'
      : (stem.length > 48 ? stem.substring(0, 48) : stem);
  return '$safeStem.$extension';
}

String ensureImageExtension(String path, String extension) {
  final current = p.extension(path).toLowerCase().replaceFirst('.', '');
  if (current == 'png' ||
      current == 'jpg' ||
      current == 'jpeg' ||
      current == 'webp' ||
      current == 'gif') {
    return path;
  }
  return '$path.$extension';
}
