import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_storage.dart';

/// Persists the user's preferred floating mini-PiP window width.
class MiniPipPreferencesStore {
  MiniPipPreferencesStore({this.directory});

  final Directory? directory;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'mini_pip_preferences.json'));
  }

  Future<double?> loadWidth() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final value = decoded['width'];
      if (value is num && value.isFinite) return value.toDouble();
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveWidth(double width) async {
    try {
      final file = await _file();
      await AppStorage.writeFileAtomically(file, jsonEncode({'width': width}));
    } catch (_) {
      // A failed preference write must never affect playback or the UI.
    }
  }
}
