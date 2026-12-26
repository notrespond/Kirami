import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../models/account.dart';
import '../../models/saved_account.dart';
import '../security/dpapi_secret_store.dart';
import 'app_storage.dart';

/// Persists non-sensitive multi-account metadata in `accounts_index.json` and
/// stores each account's session cookies/refreshToken in a separate Windows
/// DPAPI-encrypted blob (`accounts/vault/<mid>.bin`).
///
/// Never writes plaintext cookies to disk when DPAPI is unavailable.
class AccountVaultStore {
  AccountVaultStore({
    this.directory,
    SecretCipher? cipher,
    DateTime Function()? now,
  }) : _cipher = cipher ?? const MethodChannelDpapiCipher(),
       _now = now ?? DateTime.now;

  static const String indexFileName = 'accounts_index.json';
  static const int _maxPlainBytes = 64 * 1024;
  static const int _maxCipherBytes = 256 * 1024;

  final Directory? directory;
  final SecretCipher _cipher;
  final DateTime Function() _now;
  Future<void> _indexQueue = Future<void>.value();

  bool get isVaultSupported => _cipher.isSupported;

  static String entropyForMid(int mid) => 'kirami.account_vault.session.v1:$mid';

  Future<Directory> _root() async {
    final root = directory ?? await AppStorage.resolveRoot();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return root;
  }

  Future<File> _indexFile() async => File(p.join((await _root()).path, indexFileName));

  Future<File> _vaultFile(int mid) async {
    if (mid <= 0) {
      throw ArgumentError.value(mid, 'mid', 'Account mid must be positive');
    }
    final vaultDir = Directory(p.join((await _root()).path, 'accounts', 'vault'));
    if (!await vaultDir.exists()) {
      await AppStorage.retryFileSystem(() => vaultDir.create(recursive: true));
    }
    return File(p.join(vaultDir.path, '$mid.bin'));
  }

  Future<T> _serializeIndex<T>(Future<T> Function() action) {
    final next = _indexQueue.catchError((Object _) {}).then((_) => action());
    _indexQueue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  Future<SavedAccountIndex> _readIndexUnlocked() async {
    try {
      final file = await _indexFile();
      if (!await file.exists()) return const SavedAccountIndex();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const SavedAccountIndex();
      return SavedAccountIndex.fromJson(jsonDecode(raw));
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[account-vault] load index failed: $error');
      }
      return const SavedAccountIndex();
    }
  }

  Future<void> _writeIndexUnlocked(SavedAccountIndex index) async {
    final file = await _indexFile();
    await AppStorage.writeFileAtomically(file, jsonEncode(index.toJson()));
  }

  Future<SavedAccountIndex> loadIndex() => _readIndexUnlocked();

  Future<SavedAccountIndex> upsertRecord(
    Account account, {
    int? lastUsedAtMs,
    bool? hasSession,
    bool? sessionExpired,
    bool setActive = false,
  }) => _serializeIndex(() async {
    if (account.mid <= 0) return _readIndexUnlocked();
    final current = await _readIndexUnlocked();
    final existing = current.findByMid(account.mid);
    final mergedAccount = existing == null
        ? account
        : account.mergedWith(existing.account);
    final updated = SavedAccountRecord(
      account: mergedAccount,
      lastUsedAtMs: lastUsedAtMs ?? _now().millisecondsSinceEpoch,
      hasSession: hasSession ?? existing?.hasSession ?? false,
      sessionExpired: sessionExpired ?? existing?.sessionExpired ?? false,
    );
    final records = <SavedAccountRecord>[
      updated,
      for (final entry in current.accounts)
        if (entry.mid != account.mid) entry,
    ]..sort((a, b) => b.lastUsedAtMs.compareTo(a.lastUsedAtMs));
    final next = SavedAccountIndex(
      activeMid: setActive ? account.mid : current.activeMid,
      accounts: List<SavedAccountRecord>.unmodifiable(records),
    );
    await _writeIndexUnlocked(next);
    return next;
  });

  Future<SavedAccountIndex> setActiveMid(int? mid) => _serializeIndex(() async {
    final current = await _readIndexUnlocked();
    final next = SavedAccountIndex(
      activeMid: (mid != null && mid > 0) ? mid : null,
      accounts: current.accounts,
    );
    await _writeIndexUnlocked(next);
    return next;
  });

  Future<SavedAccountIndex> markSessionExpired(int mid, bool expired) =>
      _serializeIndex(() async {
        final current = await _readIndexUnlocked();
        var changed = false;
        final records = [
          for (final entry in current.accounts)
            if (entry.mid == mid && entry.sessionExpired != expired)
              () {
                changed = true;
                return entry.copyWith(sessionExpired: expired);
              }()
            else
              entry,
        ];
        if (!changed) return current;
        final next = SavedAccountIndex(
          activeMid: current.activeMid,
          accounts: List<SavedAccountRecord>.unmodifiable(records),
        );
        await _writeIndexUnlocked(next);
        return next;
      });

  /// Encrypts and writes [snapshot] into `accounts/vault/<mid>.bin`.
  ///
  /// Returns `false` if encryption is unavailable on the current platform or
  /// the payload is invalid/oversized. Never falls back to plaintext.
  Future<bool> saveSession(int mid, SavedSessionSnapshot snapshot) async {
    if (!isVaultSupported || mid <= 0 || !snapshot.isValid) return false;
    final plaintext = jsonEncode(snapshot.toJson());
    if (utf8.encode(plaintext).length > _maxPlainBytes) {
      if (kDebugMode) {
        debugPrint('[account-vault] session payload too large for mid=$mid');
      }
      return false;
    }
    try {
      final cipher = await _cipher.protect(
        plaintext,
        entropy: entropyForMid(mid),
      );
      final file = await _vaultFile(mid);
      await AppStorage.writeBytesAtomically(file, cipher);
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on SecretStoreUnavailableException {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  /// Decrypts and returns the saved session for [mid], or `null` when missing,
  /// corrupt, bound to another Windows user, or on unsupported platforms.
  Future<SavedSessionSnapshot?> readSession(int mid) async {
    if (!isVaultSupported || mid <= 0) return null;
    try {
      final file = await _vaultFile(mid);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > _maxCipherBytes) return null;
      final plain = await _cipher.unprotect(bytes, entropy: entropyForMid(mid));
      if (plain.trim().isEmpty) return null;
      final decoded = jsonDecode(plain);
      return SavedSessionSnapshot.fromJson(decoded);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on SecretStoreUnavailableException {
      return null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _deleteVaultFile(int mid) async {
    if (mid <= 0) return;
    final file = await _vaultFile(mid);
    final temp = File('${file.path}.tmp');
    for (final target in [file, temp]) {
      try {
        if (await target.exists()) {
          await AppStorage.retryFileSystem(() => target.delete());
        }
      } on FileSystemException catch (error) {
        if (kDebugMode) {
          debugPrint('[account-vault] failed to delete ${target.path}: $error');
        }
      }
    }
  }

  Future<SavedAccountIndex> removeAccount(int mid) => _serializeIndex(() async {
    await _deleteVaultFile(mid);
    final current = await _readIndexUnlocked();
    final records = [
      for (final entry in current.accounts)
        if (entry.mid != mid) entry,
    ];
    final next = SavedAccountIndex(
      activeMid: current.activeMid == mid ? null : current.activeMid,
      accounts: List<SavedAccountRecord>.unmodifiable(records),
    );
    await _writeIndexUnlocked(next);
    return next;
  });
}
