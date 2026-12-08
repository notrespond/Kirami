import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/account.dart';
import 'app_storage.dart';

/// Persists the last fully hydrated account profile so the first frame of the
/// account popover already has the signature, follower and following counts.
class AccountCacheStore {
  AccountCacheStore({this.directory});

  final Directory? directory;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.resolveRoot();
    await root.create(recursive: true);
    return File(p.join(root.path, 'account_profile.json'));
  }

  Future<Account?> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final account = Account.fromCache(decoded);
      return account.mid > 0 ? account : null;
    } catch (_) {
      // A stale or partially written cache must never block login.
      return null;
    }
  }

  Future<void> save(Account account) async {
    try {
      final file = await _file();
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(account.toJson()), flush: true);
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    } catch (_) {
      // The cache is best-effort; failing to persist must not block auth.
    }
  }

  Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Ignore cleanup failures.
    }
  }
}
