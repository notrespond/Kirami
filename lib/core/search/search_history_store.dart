import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../storage/app_storage.dart';

class SearchHistoryStore {
  SearchHistoryStore({this.directory});

  final Directory? directory;
  static const maxItems = 12;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.resolveRoot();
    await root.create(recursive: true);
    return File(p.join(root.path, 'search_history.json'));
  }

  Future<List<String>> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const [];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      final list = decoded is Map ? decoded['items'] : decoded;
      if (list is! List) return const [];
      return list
          .whereType<String>()
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .take(maxItems)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<String> items) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({'version': 1, 'items': items.take(maxItems).toList()}),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}
