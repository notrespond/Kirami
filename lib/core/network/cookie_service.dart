import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:path/path.dart' as p;

import '../../models/saved_account.dart';
import '../storage/app_storage.dart';

class CookieService {
  CookieService(this.jar);

  final CookieJar jar;
  static final _origin = Uri.https('api.bilibili.com');
  static const sessionNames = {
    'SESSDATA',
    'bili_jct',
    'DedeUserID',
    'DedeUserID__ckMd5',
    'sid',
  };

  static Future<CookieService> create({
    Directory? directory,
    List<Future<Directory?> Function()>? rootProviders,
  }) async {
    final root =
        directory ?? await AppStorage.resolveRoot(providers: rootProviders);
    final cookieDirectory = Directory(p.join(root.path, 'cookies'));
    await cookieDirectory.create(recursive: true);
    final jar = PersistCookieJar(
      ignoreExpires: false,
      persistSession: true,
      storage: FileStorage(cookieDirectory.path),
    );
    await jar.forceInit();
    return CookieService(jar);
  }

  Future<String?> read(String name, {Uri? uri}) async {
    final cookies = await jar.loadForRequest(uri ?? _origin);
    for (final cookie in cookies) {
      if (cookie.name == name && cookie.value.isNotEmpty) return cookie.value;
    }
    return null;
  }

  Future<void> saveBuvid3(String value) => saveBuvid('buvid3', value);

  Future<void> saveBuvid4(String value) => saveBuvid('buvid4', value);

  Future<void> saveBuvid(String name, String value) async {
    if (name != 'buvid3' && name != 'buvid4') {
      throw ArgumentError.value(name, 'name');
    }
    if (value.trim().isEmpty) {
      throw FormatException('$name is empty');
    }
    await jar.saveFromResponse(_origin, [
      Cookie(name, value)
        ..domain = '.bilibili.com'
        ..path = '/'
        ..secure = true
        ..httpOnly = true
        ..expires = DateTime.now().toUtc().add(const Duration(days: 365)),
    ]);
  }

  Future<List<Cookie>> sessionCookies() async =>
      (await jar.loadForRequest(_origin))
          .where((cookie) => sessionNames.contains(cookie.name))
          .toList();

  /// Captures the active session cookies plus optional `ac_time_value` refresh
  /// token without mutating the jar or touching device fingerprint cookies.
  Future<SavedSessionSnapshot> snapshotSession() async {
    final session = await sessionCookies();
    final refreshToken = (await readRefreshToken()) ?? '';
    return SavedSessionSnapshot(
      cookies: [for (final cookie in session) SavedCookieEntry.fromCookie(cookie)],
      refreshToken: refreshToken,
    );
  }

  static const refreshTokenCookie = 'ac_time_value';
  static final _passportOrigin = Uri.https('passport.bilibili.com');

  Future<String?> readRefreshToken() =>
      read(refreshTokenCookie, uri: _passportOrigin);

  Future<void> saveRefreshToken(String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    await jar.saveFromResponse(_passportOrigin, [
      Cookie(refreshTokenCookie, trimmed)
        ..domain = '.bilibili.com'
        ..path = '/'
        ..secure = true
        ..httpOnly = true
        ..expires = DateTime.now().toUtc().add(const Duration(days: 180)),
    ]);
  }

  Future<void> replaceSession(
    List<Cookie> cookies, {
    String? refreshToken,
  }) async {
    final session = cookies
        .where((cookie) => sessionNames.contains(cookie.name))
        .toList();
    if (!session.any((c) => c.name == 'SESSDATA' && c.value.isNotEmpty) ||
        !session.any((c) => c.name == 'bili_jct' && c.value.isNotEmpty)) {
      throw const FormatException('登录响应未包含完整会话 Cookie');
    }
    final previous = await sessionCookies();
    // Save replacement and expired absent cookies in a single jar operation.
    final replacements = session.map((cookie) {
      final copy = Cookie.fromSetCookieValue(cookie.toString());
      copy.domain = '.bilibili.com';
      copy.path = '/';
      copy.secure = true;
      if (copy.name == 'SESSDATA') copy.httpOnly = true;
      if (copy.maxAge != null) {
        final due = DateTime.now().toUtc().add(Duration(seconds: copy.maxAge!));
        if (copy.expires == null || due.isBefore(copy.expires!)) {
          copy.expires = due;
        }
        copy.maxAge = null;
      }
      return copy;
    }).toList();
    for (final old in previous) {
      if (!session.any((c) => c.name == old.name)) {
        replacements.add(
          Cookie(old.name, '')
            ..domain = '.bilibili.com'
            ..path = '/'
            ..maxAge = 0
            ..expires = DateTime.utc(1970),
        );
      }
    }
    await jar.saveFromResponse(_origin, replacements);
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      await saveRefreshToken(refreshToken);
    } else {
      // Clear any previous account's refresh token so sessions never mix.
      await jar.saveFromResponse(_passportOrigin, [
        Cookie(refreshTokenCookie, '')
          ..domain = '.bilibili.com'
          ..path = '/'
          ..maxAge = 0
          ..expires = DateTime.utc(1970),
      ]);
    }
  }

  Future<void> clearSession() async {
    final expired = sessionNames
        .map(
          (name) => Cookie(name, '')
            ..domain = '.bilibili.com'
            ..path = '/'
            ..maxAge = 0
            ..expires = DateTime.utc(1970),
        )
        .toList();
    await jar.saveFromResponse(_origin, expired);
    await jar.saveFromResponse(_passportOrigin, [
      Cookie(refreshTokenCookie, '')
        ..domain = '.bilibili.com'
        ..path = '/'
        ..maxAge = 0
        ..expires = DateTime.utc(1970),
    ]);
  }

  /// Includes only cookies that actually apply to this stream URL.
  Future<Map<String, String>> headersFor(Uri uri) async {
    final cookies = await jar.loadForRequest(uri);
    if (cookies.isEmpty) return const {};
    return {
      HttpHeaders.cookieHeader: cookies
          .map((cookie) => '${cookie.name}=${cookie.value}')
          .join('; '),
    };
  }
}
