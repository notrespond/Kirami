import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import '../../models/account.dart';
import '../constants/api_constants.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';

class QrSession {
  QrSession(this.dio, this.jar, this.qr);
  final Dio dio;
  final CookieJar jar;
  final LoginQr qr;
  void close() => dio.close(force: true);
}

class QrPoll {
  const QrPoll(
    this.status, {
    this.cookies = const [],
    this.refreshToken = '',
  });
  final QrStatus status;
  final List<Cookie> cookies;
  final String refreshToken;
}

class AuthService {
  AuthService(this.client, {this.adapterFactory, DateTime Function()? now})
    : now = now ?? DateTime.now;
  final BiliDioClient client;
  final HttpClientAdapter Function()? adapterFactory;
  final DateTime Function() now;

  Future<Account?> account({CancelToken? cancelToken}) async =>
      Account.fromNavigation(await client.navigation(cancelToken: cancelToken));

  /// `/x/web-interface/nav/stat` — following/follower/dynamic counts for the
  /// signed-in account. Requires a session; throws `-101` when logged out.
  Future<AccountStats> stats({CancelToken? cancelToken}) async =>
      AccountStats.fromJson(
        await client.getData(ApiConstants.navStat, cancelToken: cancelToken),
      );

  Future<QrSession> generate(CancelToken cancelToken) async {
    final jar = CookieJar();
    final dio = Dio(
      BaseOptions(
        headers: ApiConstants.headers,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    if (adapterFactory != null) dio.httpClientAdapter = adapterFactory!();
    dio.interceptors.add(CookieManager(jar));
    try {
      final buvid = await client.cookies.read('buvid3');
      if (buvid != null) {
        await jar.saveFromResponse(Uri.https('passport.bilibili.com'), [
          Cookie('buvid3', buvid)
            ..domain = '.bilibili.com'
            ..path = '/',
        ]);
      }
      final response = await dio.get<Map<String, dynamic>>(
        ApiConstants.qrGenerate,
        cancelToken: cancelToken,
        queryParameters: {'_': now().millisecondsSinceEpoch},
      );
      return QrSession(dio, jar, LoginQr.fromJson(_data(response.data), now()));
    } catch (_) {
      dio.close(force: true);
      rethrow;
    }
  }

  Future<QrPoll> poll(QrSession session, CancelToken cancelToken) async {
    final response = await session.dio.get<Map<String, dynamic>>(
      ApiConstants.qrPoll,
      queryParameters: {
        'qrcode_key': session.qr.key,
        '_': now().millisecondsSinceEpoch,
      },
      cancelToken: cancelToken,
    );
    final data = _data(response.data);
    final status = switch (data['code']) {
      86101 => QrStatus.waiting,
      86090 => QrStatus.scanned,
      86038 => QrStatus.expired,
      0 => QrStatus.verifying,
      final int code => throw BiliApiException(
        code,
        data['message']?.toString() ?? '二维码状态异常',
      ),
      _ => throw const FormatException('二维码状态响应不完整'),
    };
    if (status != QrStatus.verifying) return QrPoll(status);
    final cookies = await session.jar.loadForRequest(
      Uri.https('api.bilibili.com'),
    );
    if (!cookies.any((c) => c.name == 'SESSDATA' && c.value.isNotEmpty) ||
        !cookies.any((c) => c.name == 'bili_jct' && c.value.isNotEmpty)) {
      throw const FormatException('扫码成功但未收到完整登录 Cookie，请刷新重试');
    }
    final refreshToken = data['refresh_token']?.toString().trim() ?? '';
    return QrPoll(status, cookies: cookies, refreshToken: refreshToken);
  }

  /// Verify the new session before replacing the current account on disk.
  Future<Account> verify(QrSession session, CancelToken cancelToken) async {
    final response = await session.dio.get<Map<String, dynamic>>(
      '${ApiConstants.baseUrl}${ApiConstants.navigation}',
      cancelToken: cancelToken,
    );
    final account = Account.fromNavigation(_data(response.data));
    if (account == null) throw const BiliApiException(-101, '登录状态验证失败');
    return account;
  }

  /// Verifies a saved cookie snapshot in an isolated Dio + CookieJar so the
  /// active session stays untouched if the candidate account is expired or the
  /// network fails.
  Future<Account> verifyCookies(
    List<Cookie> cookies, {
    CancelToken? cancelToken,
  }) async {
    final jar = CookieJar();
    final dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.baseUrl,
        headers: ApiConstants.headers,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    if (adapterFactory != null) dio.httpClientAdapter = adapterFactory!();
    dio.interceptors.add(CookieManager(jar));
    try {
      final apiOrigin = Uri.https('api.bilibili.com');
      final buvid3 = await client.cookies.read('buvid3');
      final buvid4 = await client.cookies.read('buvid4');
      await jar.saveFromResponse(apiOrigin, [
        if (buvid3 != null && buvid3.isNotEmpty)
          Cookie('buvid3', buvid3)
            ..domain = '.bilibili.com'
            ..path = '/',
        if (buvid4 != null && buvid4.isNotEmpty)
          Cookie('buvid4', buvid4)
            ..domain = '.bilibili.com'
            ..path = '/',
        ...cookies,
      ]);
      final response = await dio.get<Map<String, dynamic>>(
        ApiConstants.navigation,
        cancelToken: cancelToken,
      );
      final account = Account.fromNavigation(_data(response.data));
      if (account == null) throw const BiliApiException(-101, '登录状态已过期');
      return account;
    } finally {
      dio.close(force: true);
    }
  }

  static Map<String, dynamic> _data(Map<String, dynamic>? body) {
    if (body == null || body['code'] is! int) {
      throw const FormatException('接口响应不完整');
    }
    if (body['code'] != 0) {
      throw BiliApiException(
        body['code'] as int,
        body['message']?.toString() ?? '请求失败',
      );
    }
    if (body['data'] is! Map<String, dynamic>) {
      throw const FormatException('接口数据不完整');
    }
    return body['data'] as Map<String, dynamic>;
  }
}
