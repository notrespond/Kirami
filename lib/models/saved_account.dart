import 'dart:io';

import 'account.dart';

/// Serializable cookie snapshot stored exclusively inside the DPAPI-encrypted
/// per-account vault file (`accounts/vault/<mid>.bin`).
class SavedCookieEntry {
  const SavedCookieEntry({
    required this.name,
    required this.value,
    this.domain = '.bilibili.com',
    this.path = '/',
    this.secure = true,
    this.httpOnly = false,
    this.expiresMs,
  });

  final String name;
  final String value;
  final String domain;
  final String path;
  final bool secure;
  final bool httpOnly;
  final int? expiresMs;

  factory SavedCookieEntry.fromCookie(Cookie cookie) => SavedCookieEntry(
    name: cookie.name,
    value: cookie.value,
    domain: (cookie.domain != null && cookie.domain!.isNotEmpty)
        ? cookie.domain!
        : '.bilibili.com',
    path: (cookie.path != null && cookie.path!.isNotEmpty) ? cookie.path! : '/',
    secure: cookie.secure,
    httpOnly: cookie.httpOnly,
    expiresMs: cookie.expires?.toUtc().millisecondsSinceEpoch,
  );

  Cookie toCookie() {
    final cookie = Cookie(name, value)
      ..domain = domain
      ..path = path
      ..secure = secure
      ..httpOnly = httpOnly;
    if (expiresMs != null && expiresMs! > 0) {
      cookie.expires = DateTime.fromMillisecondsSinceEpoch(
        expiresMs!,
        isUtc: true,
      );
    }
    return cookie;
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    'secure': secure,
    'httpOnly': httpOnly,
    if (expiresMs != null) 'expiresMs': expiresMs,
  };

  static SavedCookieEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString() ?? '';
    final value = raw['value']?.toString() ?? '';
    if (name.isEmpty || value.isEmpty) return null;
    final rawExpires = raw['expiresMs'];
    return SavedCookieEntry(
      name: name,
      value: value,
      domain: raw['domain']?.toString().isNotEmpty == true
          ? raw['domain']!.toString()
          : '.bilibili.com',
      path: raw['path']?.toString().isNotEmpty == true
          ? raw['path']!.toString()
          : '/',
      secure: raw['secure'] != false,
      httpOnly: raw['httpOnly'] == true,
      expiresMs: rawExpires is num ? rawExpires.toInt() : null,
    );
  }
}

/// Encrypted credential snapshot for one Bilibili account.
class SavedSessionSnapshot {
  const SavedSessionSnapshot({
    required this.cookies,
    this.refreshToken = '',
  });

  final List<SavedCookieEntry> cookies;
  final String refreshToken;

  bool get isValid =>
      cookies.any((c) => c.name == 'SESSDATA' && c.value.isNotEmpty) &&
      cookies.any((c) => c.name == 'bili_jct' && c.value.isNotEmpty);

  int? get sessionMid {
    for (final cookie in cookies) {
      if (cookie.name == 'DedeUserID') {
        final parsed = int.tryParse(cookie.value);
        if (parsed != null && parsed > 0) return parsed;
      }
    }
    return null;
  }

  List<Cookie> toCookies() => [for (final entry in cookies) entry.toCookie()];

  Map<String, Object?> toJson() => {
    'version': 1,
    'cookies': [for (final entry in cookies) entry.toJson()],
    if (refreshToken.isNotEmpty) 'refreshToken': refreshToken,
  };

  static SavedSessionSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawCookies = raw['cookies'];
    if (rawCookies is! List) return null;
    final cookies = <SavedCookieEntry>[];
    for (final item in rawCookies) {
      final entry = SavedCookieEntry.fromJson(item);
      if (entry != null) cookies.add(entry);
    }
    final snapshot = SavedSessionSnapshot(
      cookies: List<SavedCookieEntry>.unmodifiable(cookies),
      refreshToken: raw['refreshToken']?.toString().trim() ?? '',
    );
    return snapshot.isValid ? snapshot : null;
  }
}

/// Non-sensitive metadata persisted in `accounts_index.json`.
///
/// Never contains cookies, `SESSDATA`, `bili_jct`, or `refreshToken`.
class SavedAccountRecord {
  const SavedAccountRecord({
    required this.account,
    required this.lastUsedAtMs,
    this.hasSession = false,
    this.sessionExpired = false,
  });

  final Account account;
  final int lastUsedAtMs;
  final bool hasSession;
  final bool sessionExpired;

  int get mid => account.mid;

  SavedAccountRecord copyWith({
    Account? account,
    int? lastUsedAtMs,
    bool? hasSession,
    bool? sessionExpired,
  }) => SavedAccountRecord(
    account: account ?? this.account,
    lastUsedAtMs: lastUsedAtMs ?? this.lastUsedAtMs,
    hasSession: hasSession ?? this.hasSession,
    sessionExpired: sessionExpired ?? this.sessionExpired,
  );

  Map<String, Object?> toJson() => {
    'account': account.toJson(),
    'last_used_at_ms': lastUsedAtMs,
    'has_session': hasSession,
    'session_expired': sessionExpired,
  };

  static SavedAccountRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawAccount = raw['account'];
    if (rawAccount is! Map) return null;
    final account = Account.fromCache(Map<String, dynamic>.from(rawAccount));
    if (account.mid <= 0) return null;
    final rawLast = raw['last_used_at_ms'];
    return SavedAccountRecord(
      account: account,
      lastUsedAtMs: rawLast is num ? rawLast.toInt() : 0,
      hasSession: raw['has_session'] == true,
      sessionExpired: raw['session_expired'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedAccountRecord &&
      other.account == account &&
      other.lastUsedAtMs == lastUsedAtMs &&
      other.hasSession == hasSession &&
      other.sessionExpired == sessionExpired;

  @override
  int get hashCode =>
      Object.hash(account, lastUsedAtMs, hasSession, sessionExpired);
}

class SavedAccountIndex {
  const SavedAccountIndex({
    this.activeMid,
    this.accounts = const [],
  });

  final int? activeMid;
  final List<SavedAccountRecord> accounts;

  SavedAccountRecord? findByMid(int mid) {
    for (final entry in accounts) {
      if (entry.mid == mid) return entry;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    if (activeMid != null && activeMid! > 0) 'active_mid': activeMid,
    'accounts': [for (final entry in accounts) entry.toJson()],
  };

  static SavedAccountIndex fromJson(Object? raw) {
    if (raw is! Map) return const SavedAccountIndex();
    final rawAccounts = raw['accounts'];
    final records = <SavedAccountRecord>[];
    final seen = <int>{};
    if (rawAccounts is List) {
      for (final item in rawAccounts) {
        final record = SavedAccountRecord.fromJson(item);
        if (record != null && seen.add(record.mid)) {
          records.add(record);
        }
      }
    }
    records.sort((a, b) => b.lastUsedAtMs.compareTo(a.lastUsedAtMs));
    final rawActive = raw['active_mid'];
    final activeMid = rawActive is num && rawActive.toInt() > 0
        ? rawActive.toInt()
        : null;
    return SavedAccountIndex(
      activeMid: activeMid,
      accounts: List<SavedAccountRecord>.unmodifiable(records),
    );
  }
}

/// Outcome returned by [AccountController.switchAccount].
enum AccountSwitchStatus {
  switched,
  alreadyActive,
  expired,
  missingSession,
  vaultUnavailable,
  networkError,
  cancelled,
}

class AccountSwitchResult {
  const AccountSwitchResult(this.status, {this.account, this.message});

  final AccountSwitchStatus status;
  final Account? account;
  final String? message;

  bool get ok =>
      status == AccountSwitchStatus.switched ||
      status == AccountSwitchStatus.alreadyActive;
}
