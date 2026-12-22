import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/profile_preferences.dart';
import 'app_storage.dart';

/// Persists personal-space display preferences separately from the global
/// application settings so they can be loaded before the first profile frame.
class ProfilePreferencesStore {
  ProfilePreferencesStore({this.directory});

  final Directory? directory;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'profile_preferences.json'));
  }

  Future<ProfilePreferences> load() async {
    final file = await _file();
    if (!await file.exists()) return const ProfilePreferences();
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return const ProfilePreferences();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('个人主页偏好文件格式无效');
    }
    return ProfilePreferences.fromJson(decoded);
  }

  Future<void> save(ProfilePreferences preferences) async {
    final file = await _file();
    await AppStorage.writeFileAtomically(
      file,
      jsonEncode(preferences.toJson()),
    );
  }
}
