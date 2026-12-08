import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/download_task.dart';
import '../storage/app_storage.dart';

class DownloadStore {
  DownloadStore({this.directory});

  final Directory? directory;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.resolveRoot();
    await root.create(recursive: true);
    return File(p.join(root.path, 'downloads.json'));
  }

  Future<List<DownloadTask>> load() async {
    final file = await _file();
    if (!await file.exists()) return const [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    final list = decoded is Map ? decoded['items'] : decoded;
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map<String, dynamic>) DownloadTask.fromJson(entry),
    ];
  }

  Future<void> save(List<DownloadTask> tasks) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'items': [for (final t in tasks) t.toJson()],
      }),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}
