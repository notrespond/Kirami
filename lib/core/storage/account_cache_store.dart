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
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.catchError((Object _) {}).then((_) => action());
    _queue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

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

  Future<void> save(Account account) => _serialized(() async {
    try {
      final file = await _file();
      await AppStorage.writeFileAtomically(file, jsonEncode(account.toJson()));
    } catch (_) {
      // The cache is best-effort; failing to persist must not block auth.
    }
  });

  Future<void> clear() => _serialized(() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        await AppStorage.retryFileSystem(() => file.delete());
      }
    } catch (_) {
      // Ignore cleanup failures.
    }
  });
}
