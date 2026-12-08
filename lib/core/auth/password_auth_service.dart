import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import '../../models/account.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';
import 'captcha_local_server.dart';

export 'captcha_local_server.dart';

class PasswordAuthException implements Exception {
  const PasswordAuthException(this.message, {this.code});

  final int? code;
  final String message;

  @override
  String toString() => message;
}

class RsaKeyInfo {
  const RsaKeyInfo({required this.hash, required this.pem});

  final String hash;
  final String pem;
}

class CaptchaChallenge {
  const CaptchaChallenge({
    required this.token,
    required this.gt,
    required this.challenge,
  });

  final String token;
  final String gt;
  final String challenge;
}

class SmsRiskContext {
  const SmsRiskContext({
    required this.tmpToken,
    required this.requestId,
    required this.goUrl,
    required this.maskedPhone,
  });

  final String tmpToken;
  final String requestId;
  final String goUrl;
  final String maskedPhone;
}

sealed class PasswordLoginOutcome {
  const PasswordLoginOutcome();
}

class PasswordLoginSuccess extends PasswordLoginOutcome {
  const PasswordLoginSuccess({required this.account, this.refreshToken = ''});

  final Account account;
  final String refreshToken;
}

class PasswordLoginNeedsSms extends PasswordLoginOutcome {
  const PasswordLoginNeedsSms({required this.risk});

  final SmsRiskContext risk;
}

/// Maps Bilibili Web Passport (password & SMS) error codes to localized text.
String mapPasswordLoginError(int code, String? serverMessage) {
  switch (code) {
    case 1002:
      return '手机号格式不正确，请核对后重试';
    case 1003:
      return '验证码已过期或不存在，请重新获取';
    case 1006:
      return '该手机号未绑定或尚未注册账号';
    case 1007:
      return '短信验证码错误，请核对后重试';
    case 86203:
      return '短信发送过于频繁，请稍后再试';
    case -629:
      return '账号或密码错误，请核对后重试';
    case -105:
      return '人机验证无效或已过期，请重新验证';
    case -653:
      return '账号或密码格式无效';
    case -662:
      return '登录校验已超时，请重新提交';
    case -400:
      return '请求参数异常，请重试';
    case -2100:
      return '当前账号需先完成安全验证';
    default:
      final msg = serverMessage?.trim() ?? '';
      return msg.isNotEmpty ? msg : '登录失败（错误码 $code），请重试';
  }
}

/// Parses an ASN.1 SPKI (`BEGIN PUBLIC KEY`) or PKCS#1 (`BEGIN RSA PUBLIC KEY`)
/// PEM into `(modulus, exponent)`.
({BigInt modulus, BigInt exponent}) parseRsaPublicKeyFromPem(String pem) {
  final stripped = pem
      .replaceAll(RegExp(r'-----BEGIN [^-]+-----'), '')
      .replaceAll(RegExp(r'-----END [^-]+-----'), '')
      .replaceAll(RegExp(r'\s+'), '');
  if (stripped.isEmpty) {
    throw const FormatException('RSA 公钥为空');
  }
  final bytes = base64Decode(stripped);
  final reader = _DerReader(bytes);
  final outer = reader.readSequence();
  final first = outer.readElement();
  if (first.tag == 0x02) {
    // PKCS#1 RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }
    final modulus = _bytesToBigInt(first.content);
    final exp = _bytesToBigInt(outer.readIntegerBytes());
    return (modulus: modulus, exponent: exp);
  }
  if (first.tag == 0x30) {
    // SubjectPublicKeyInfo ::= SEQUENCE { algorithm AlgorithmIdentifier, subjectPublicKey BIT STRING }
    final bitString = outer.readBitStringBytes();
    final inner = _DerReader(bitString).readSequence();
    final modulus = _bytesToBigInt(inner.readIntegerBytes());
    final exp = _bytesToBigInt(inner.readIntegerBytes());
    return (modulus: modulus, exponent: exp);
  }
  throw const FormatException('不支持的 RSA 公钥结构');
}

/// Encrypts [plainText] using RSAES-PKCS1-v1_5 and returns Base64 ciphertext.
String rsaEncryptPkcs1v15(
  String plainText,
  String publicKeyPem, {
  Random? random,
}) {
  final key = parseRsaPublicKeyFromPem(publicKeyPem);
  final k = (key.modulus.bitLength + 7) ~/ 8;
  final message = utf8.encode(plainText);
  if (message.length > k - 11) {
    throw const PasswordAuthException('密码长度超出加密限制');
  }
  final rng = random ?? Random.secure();
  final psLen = k - message.length - 3;
  final em = Uint8List(k);
  em[0] = 0x00;
  em[1] = 0x02;
  for (var i = 0; i < psLen; i++) {
    em[2 + i] = 1 + rng.nextInt(255);
  }
  em[2 + psLen] = 0x00;
  em.setRange(3 + psLen, k, message);

  final m = _bytesToBigInt(em);
  final c = m.modPow(key.exponent, key.modulus);
  return base64Encode(_bigIntToBytes(c, k));
}

BigInt _bytesToBigInt(Uint8List bytes) {
  var result = BigInt.zero;
  for (final byte in bytes) {
    result = (result << 8) | BigInt.from(byte);
  }
  return result;
}

Uint8List _bigIntToBytes(BigInt value, int length) {
  final out = Uint8List(length);
  var current = value;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (current & BigInt.from(0xff)).toInt();
    current = current >> 8;
  }
  return out;
}

class _DerElement {
  const _DerElement(this.tag, this.content);
  final int tag;
  final Uint8List content;
}

class _DerReader {
  _DerReader(this.bytes);

  final Uint8List bytes;
  int _offset = 0;

  _DerElement readElement() {
    if (_offset >= bytes.length) {
      throw const FormatException('ASN.1 数据意外结束');
    }
    final tag = bytes[_offset++];
    final length = _readLength();
    if (_offset + length > bytes.length) {
      throw const FormatException('ASN.1 长度越界');
    }
    final slice = Uint8List.sublistView(bytes, _offset, _offset + length);
    _offset += length;
    return _DerElement(tag, slice);
  }

  int _readLength() {
    if (_offset >= bytes.length) {
      throw const FormatException('ASN.1 长度缺失');
    }
    final first = bytes[_offset++];
    if ((first & 0x80) == 0) return first;
    final count = first & 0x7f;
    if (count == 0 || count > 4 || _offset + count > bytes.length) {
      throw const FormatException('无效 ASN.1 长度');
    }
    var length = 0;
    for (var i = 0; i < count; i++) {
      length = (length << 8) | bytes[_offset++];
    }
    return length;
  }

  _DerReader readSequence() {
    final el = readElement();
    if (el.tag != 0x30) {
      throw const FormatException('期望 ASN.1 SEQUENCE');
    }
    return _DerReader(el.content);
  }

  Uint8List readIntegerBytes() {
    final el = readElement();
    if (el.tag != 0x02) {
      throw const FormatException('期望 ASN.1 INTEGER');
    }
    return el.content;
  }

  Uint8List readBitStringBytes() {
    final el = readElement();
    if (el.tag != 0x03 || el.content.isEmpty) {
      throw const FormatException('期望 ASN.1 BIT STRING');
    }
    // Skip unused-bits octet.
    return Uint8List.sublistView(el.content, 1);
  }
}

/// Backwards-compatible loopback bridge wrapper backed by [CaptchaLocalServer].
class LoopbackGeetestBridge {
  LoopbackGeetestBridge({
    this.timeout = const Duration(seconds: 120),
    this.onCallbackReceived,
    Random? random,
  }) : _server = CaptchaLocalServer.isolated(random: random);

  final Duration timeout;
  final void Function()? onCallbackReceived;
  final CaptchaLocalServer _server;

  CaptchaChallengeHandle? _handle;

  int? get port => _server.port;
  String? get nonce => _handle?.nonce;
  Uri? get captchaUri => _handle?.uri;

  Future<GeetestResult> get future {
    final handle = _handle;
    if (handle == null) {
      return Future<GeetestResult>.error(
        StateError('LoopbackGeetestBridge has not been started'),
      );
    }
    return handle.future;
  }

  Future<Uri> start({required String gt, required String challenge}) async {
    final handle = await _server.startChallenge(
      gt: gt,
      challenge: challenge,
      timeout: timeout,
      onBrowserCallbackReceived: () {
        onCallbackReceived?.call();
        unawaited(_server.shutdown());
      },
    );
    _handle = handle;
    return handle.uri;
  }

  Future<void> cancel() async {
    _server.cancelChallenge(_handle?.nonce);
    await close();
  }

  Future<void> close() => _server.shutdown();
}

typedef PasswordAuthService = BiliAuthService;

/// Unified Bilibili Web Passport authentication service supporting SMS code
/// login, RSA-encrypted password login, and Geetest challenge preparation.
class BiliAuthService {
  BiliAuthService(
    this.client, {
    this.adapterFactory,
    Future<void> Function(Uri url)? launchBrowser,
    this.onBringAppToFront,
  }) : _launchBrowser = launchBrowser ?? _defaultLaunchBrowser;

  final BiliDioClient client;
  final HttpClientAdapter Function()? adapterFactory;
  final Future<void> Function(Uri url) _launchBrowser;
  final void Function()? onBringAppToFront;

  Dio? _sessionDio;
  CookieJar? _sessionJar;

  static Future<void> _defaultLaunchBrowser(Uri url) async {
    await Process.start('cmd', [
      '/c',
      'start',
      '',
      url.toString(),
    ], runInShell: true);
  }

  /// Ensures `buvid3` and `buvid4` exist in the shared CookieJar and Passport
  /// session jar before captcha, SMS, or password login requests run.
  Future<void> ensureBuvid({CancelToken? cancelToken}) async {
    await _ensureSession();
  }

  Future<(Dio, CookieJar)> _ensureSession() async {
    var buvid3 = await client.cookies.read('buvid3');
    var buvid4 = await client.cookies.read('buvid4');
    if (buvid3 == null || buvid3.isEmpty || buvid4 == null || buvid4.isEmpty) {
      await client.initialize();
      buvid3 = await client.cookies.read('buvid3');
      buvid4 = await client.cookies.read('buvid4');
    }

    var dio = _sessionDio;
    var jar = _sessionJar;
    if (dio == null || jar == null) {
      jar = CookieJar();
      dio = Dio(
        BaseOptions(
          headers: {
            ...ApiConstants.headers,
            'Origin': 'https://passport.bilibili.com',
            'Referer': 'https://passport.bilibili.com/login',
          },
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      if (adapterFactory != null) dio.httpClientAdapter = adapterFactory!();
      dio.interceptors.add(CookieManager(jar));
      _sessionDio = dio;
      _sessionJar = jar;
    }

    final initialCookies = <Cookie>[
      if (buvid3 != null && buvid3.isNotEmpty)
        Cookie('buvid3', buvid3)
          ..domain = '.bilibili.com'
          ..path = '/',
      if (buvid4 != null && buvid4.isNotEmpty)
        Cookie('buvid4', buvid4)
          ..domain = '.bilibili.com'
          ..path = '/',
    ];
    if (initialCookies.isNotEmpty) {
      await jar.saveFromResponse(
        Uri.https('passport.bilibili.com'),
        initialCookies,
      );
    }
    return (dio, jar);
  }

  Future<CaptchaChallenge> fetchGeetestChallenge({
    CancelToken? cancelToken,
  }) async {
    final (dio, _) = await _ensureSession();
    final response = await dio.get<Map<String, dynamic>>(
      ApiConstants.passportCaptcha,
      queryParameters: const {
        'ad_type': 'geetest',
        'source': 'main-fe-header',
      },
      cancelToken: cancelToken,
    );
    final captchaData = _unwrapPassportData(response.data);
    final token = captchaData['token']?.toString() ?? '';
    final geetest = captchaData['geetest'];
    final gt = geetest is Map ? geetest['gt']?.toString() ?? '' : '';
    final challenge =
        geetest is Map ? geetest['challenge']?.toString() ?? '' : '';
    if (token.isEmpty || gt.isEmpty || challenge.isEmpty) {
      throw const PasswordAuthException('未能获取人机验证参数，请稍后重试');
    }
    return CaptchaChallenge(token: token, gt: gt, challenge: challenge);
  }

  Future<RsaKeyInfo> fetchRsaKey({CancelToken? cancelToken}) async {
    final (dio, _) = await _ensureSession();
    final response = await dio.get<Map<String, dynamic>>(
      ApiConstants.passportWebKey,
      cancelToken: cancelToken,
    );
    final keyData = _unwrapPassportData(response.data);
    final hash = keyData['hash']?.toString() ?? '';
    final pem = keyData['key']?.toString() ?? '';
    if (hash.isEmpty || pem.isEmpty) {
      throw const PasswordAuthException('未能获取加密公钥，请稍后重试');
    }
    return RsaKeyInfo(hash: hash, pem: pem);
  }

  Future<({RsaKeyInfo rsaKey, CaptchaChallenge captcha})> prepareLogin({
    CancelToken? cancelToken,
  }) async {
    await ensureBuvid(cancelToken: cancelToken);
    final results = await Future.wait([
      fetchRsaKey(cancelToken: cancelToken),
      fetchGeetestChallenge(cancelToken: cancelToken),
    ]);
    return (
      rsaKey: results[0] as RsaKeyInfo,
      captcha: results[1] as CaptchaChallenge,
    );
  }

  Future<void> openCaptchaInBrowser(Uri captchaUri) =>
      _launchBrowser(captchaUri);

  Future<String> sendSmsCode({
    int cid = 86,
    required String tel,
    required String captchaToken,
    required GeetestResult geetest,
    CancelToken? cancelToken,
  }) async {
    final (dio, _) = await _ensureSession();
    final response = await dio.post<Map<String, dynamic>>(
      ApiConstants.passportSmsSend,
      data: {
        'cid': cid,
        'tel': tel,
        'source': 'main-fe-header',
        'token': captchaToken,
        'challenge': geetest.challenge,
        'validate': geetest.validate,
        'seccode': geetest.seccode,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
      cancelToken: cancelToken,
    );
    final data = _unwrapPassportData(response.data);
    final captchaKey = data['captcha_key']?.toString() ?? '';
    if (captchaKey.isEmpty) {
      throw const PasswordAuthException('未能获取短信回执标识，请重试');
    }
    return captchaKey;
  }

  Future<PasswordLoginOutcome> loginWithSms({
    int cid = 86,
    required String tel,
    required String code,
    required String captchaKey,
    CancelToken? cancelToken,
  }) async {
    final (dio, jar) = await _ensureSession();
    final response = await dio.post<Map<String, dynamic>>(
      ApiConstants.passportSmsLogin,
      data: {
        'cid': cid,
        'tel': tel,
        'code': code,
        'captcha_key': captchaKey,
        'keep': 0,
        'source': 'main-fe-header',
        'go_url': 'https://www.bilibili.com/',
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
      cancelToken: cancelToken,
    );
    return _handlePassportLoginResult(dio, jar, response.data, cancelToken);
  }

  Future<PasswordLoginOutcome> submitPasswordLogin({
    required String username,
    required String password,
    required RsaKeyInfo rsaKey,
    required String captchaToken,
    required GeetestResult geetest,
    CancelToken? cancelToken,
  }) async {
    final (dio, jar) = await _ensureSession();
    // Never log or persist plaintext password; encrypt hash + password in RAM.
    final encrypted = rsaEncryptPkcs1v15(
      '${rsaKey.hash}$password',
      rsaKey.pem,
    );
    final response = await dio.post<Map<String, dynamic>>(
      ApiConstants.passportWebLogin,
      data: {
        'username': username,
        'password': encrypted,
        'keep': 0,
        'token': captchaToken,
        'challenge': geetest.challenge,
        'validate': geetest.validate,
        'seccode': geetest.seccode,
        'source': 'main-fe-header',
        'go_url': 'https://www.bilibili.com/',
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
      cancelToken: cancelToken,
    );
    return _handlePassportLoginResult(dio, jar, response.data, cancelToken);
  }

  Future<PasswordLoginOutcome> _handlePassportLoginResult(
    Dio dio,
    CookieJar jar,
    Map<String, dynamic>? body,
    CancelToken? cancelToken,
  ) async {
    final data = _unwrapPassportData(body);
    final status = data['status'];
    if (status == null || status == 0) {
      final refreshToken = data['refresh_token']?.toString() ?? '';
      final account = await _commitSession(
        dio,
        jar,
        cancelToken,
        refreshToken: refreshToken,
      );
      return PasswordLoginSuccess(
        account: account,
        refreshToken: refreshToken,
      );
    }

    if (status == 2) {
      final rawUrl = data['url']?.toString() ?? '';
      final uri = Uri.tryParse(rawUrl);
      final tmpToken =
          uri?.queryParameters['tmp_token'] ??
          uri?.queryParameters['tmp_code'] ??
          '';
      final requestId =
          uri?.queryParameters['request_id'] ??
          uri?.queryParameters['requestId'] ??
          '';
      if (tmpToken.isEmpty) {
        throw const PasswordAuthException(
          '当前登录触发风控但未返回验证凭据，请改用扫码登录',
        );
      }
      final maskedPhone = await _fetchMaskedPhone(
        dio,
        tmpToken,
        cancelToken: cancelToken,
      );
      return PasswordLoginNeedsSms(
        risk: SmsRiskContext(
          tmpToken: tmpToken,
          requestId: requestId,
          goUrl: rawUrl,
          maskedPhone: maskedPhone,
        ),
      );
    }

    final msg = data['message']?.toString().trim() ?? '';
    throw PasswordAuthException(
      msg.isNotEmpty ? msg : '需要进一步安全验证（状态 $status），请改用扫码登录',
      code: status is int ? status : null,
    );
  }

  Future<String> _fetchMaskedPhone(
    Dio dio,
    String tmpToken, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await dio.get<Map<String, dynamic>>(
        ApiConstants.safecenterUserInfo,
        queryParameters: {'tmp_code': tmpToken},
        cancelToken: cancelToken,
      );
      final data = _unwrapPassportData(resp.data);
      final accountInfo = data['account_info'];
      if (accountInfo is Map) {
        final hideTel = accountInfo['hide_tel']?.toString() ?? '';
        if (hideTel.isNotEmpty) return hideTel;
      }
      final tel = data['hide_tel']?.toString() ?? data['tel']?.toString() ?? '';
      return tel.isNotEmpty ? tel : '已绑定手机号';
    } catch (_) {
      return '已绑定手机号';
    }
  }

  Future<String> sendRiskSms({
    required SmsRiskContext risk,
    CancelToken? cancelToken,
  }) async {
    final (dio, _) = await _ensureSession();
    final resp = await dio.post<Map<String, dynamic>>(
      ApiConstants.safecenterSmsSend,
      data: {
        'tmp_code': risk.tmpToken,
        'sms_type': 'loginTelCheck',
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
      cancelToken: cancelToken,
    );
    final data = _unwrapPassportData(resp.data);
    final captchaKey = data['captcha_key']?.toString() ?? '';
    if (captchaKey.isEmpty) {
      throw const PasswordAuthException('未能发送短信验证码，请稍后重试或改用扫码登录');
    }
    return captchaKey;
  }

  Future<Account> verifyRiskSms({
    required SmsRiskContext risk,
    required String smsCode,
    required String captchaKey,
    CancelToken? cancelToken,
  }) async {
    final (dio, jar) = await _ensureSession();
    final verifyResp = await dio.post<Map<String, dynamic>>(
      ApiConstants.safecenterTelVerify,
      data: {
        'type': 'loginTelCheck',
        'tmp_code': risk.tmpToken,
        'request_id': risk.requestId,
        'code': smsCode,
        'captcha_key': captchaKey,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
      cancelToken: cancelToken,
    );
    final verifyData = _unwrapPassportData(verifyResp.data);
    final exchangeCode = verifyData['code']?.toString() ?? '';
    if (exchangeCode.isNotEmpty) {
      final exResp = await dio.post<Map<String, dynamic>>(
        ApiConstants.passportExchangeCookie,
        data: {
          'source': 'risk',
          'code': exchangeCode,
          'go_url': 'https://www.bilibili.com/',
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
        cancelToken: cancelToken,
      );
      _unwrapPassportData(exResp.data);
    }
    return _commitSession(dio, jar, cancelToken);
  }

  Future<Account> _commitSession(
    Dio dio,
    CookieJar jar,
    CancelToken? cancelToken, {
    String refreshToken = '',
  }) async {
    final cookies = await jar.loadForRequest(Uri.https('api.bilibili.com'));
    if (!cookies.any((c) => c.name == 'SESSDATA' && c.value.isNotEmpty) ||
        !cookies.any((c) => c.name == 'bili_jct' && c.value.isNotEmpty)) {
      throw const PasswordAuthException('登录成功但未收到完整会话 Cookie');
    }
    final navResp = await dio.get<Map<String, dynamic>>(
      '${ApiConstants.baseUrl}${ApiConstants.navigation}',
      cancelToken: cancelToken,
    );
    final navBody = navResp.data;
    if (navBody == null ||
        navBody['code'] != 0 ||
        navBody['data'] is! Map<String, dynamic>) {
      throw const PasswordAuthException('账号状态验证失败');
    }
    final account = Account.fromNavigation(
      navBody['data'] as Map<String, dynamic>,
    );
    if (account == null) {
      throw const PasswordAuthException('账号信息解析失败');
    }
    await client.cookies.replaceSession(
      cookies,
      refreshToken: refreshToken,
    );
    return account;
  }

  static Map<String, dynamic> _unwrapPassportData(Map<String, dynamic>? body) {
    if (body == null || body['code'] is! int) {
      throw const PasswordAuthException('接口响应不完整，请重试');
    }
    final code = body['code'] as int;
    if (code != 0) {
      throw PasswordAuthException(
        mapPasswordLoginError(code, body['message']?.toString()),
        code: code,
      );
    }
    final data = body['data'];
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return const <String, dynamic>{};
  }

  void dispose() {
    _sessionDio?.close(force: true);
    _sessionDio = null;
    _sessionJar = null;
  }
}
