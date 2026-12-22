import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_storage.dart';
import '../../models/app_settings.dart';

class SettingsStore {
  SettingsStore({this.directory});

  final Directory? directory;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'settings.json'));
  }

  /// Whether a settings file already existed before this launch. Used to
  /// distinguish a fresh install from an upgrade that predates
  /// `lastSeenAppVersion`.
  Future<bool> exists() async => (await _file()).exists();

  Future<AppSettings> load() async {
    final file = await _file();
    if (!await file.exists()) return const AppSettings();
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) {
      throw const FormatException('设置文件为空');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('设置文件格式无效');
    }
    return AppSettings.fromJson(decoded);
  }

  Future<void> save(AppSettings settings) async {
    final file = await _file();
    await AppStorage.writeFileAtomically(file, jsonEncode(settings.toJson()));
  }
}
