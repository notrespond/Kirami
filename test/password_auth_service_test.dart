import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/auth/password_auth_service.dart';
import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_test.dart' show accountFixture;

// Small deterministic 512-bit RSA keypair generated from two 256-bit primes
// strictly for local PKCS#1 v1.5 encrypt/decrypt verification in unit tests.
final _testP = BigInt.parse(
  'd9b7c8e5f1a39467b2d1c8e3f5a7b9c1d3e5f7a9b1c3d5e7f9a1b3c5d7e9f1b3',
  radix: 16,
);
final _testQ = BigInt.parse(
  'c5a9b7d3e1f9c7b5a3d1e9f7c5b3a1d9e7f5c3b1a9d7e5f3c1b9a7d5e3f1c9a7',
  radix: 16,
);

({BigInt n, BigInt e, BigInt d}) _buildTestRsaKeypair() {
  // Ensure actual primes via nextProbablePrime-style Miller-Rabin in pure Dart.
  BigInt nextPrime(BigInt start) {
    var candidate = start.isEven ? start + BigInt.one : start;
    while (!_isProbablePrime(candidate)) {
      candidate += BigInt.two;
    }
    return candidate;
  }

  final p = nextPrime(_testP);
  final q = nextPrime(_testQ);
  final n = p * q;
  final phi = (p - BigInt.one) * (q - BigInt.one);
  final e = BigInt.from(65537);
  final d = e.modInverse(phi);
  return (n: n, e: e, d: d);
}

bool _isProbablePrime(BigInt n) {
  if (n < BigInt.two) return false;
  for (final small in [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37]) {
    final p = BigInt.from(small);
    if (n == p) return true;
    if (n % p == BigInt.zero) return false;
  }
  var d = n - BigInt.one;
  var r = 0;
  while (d.isEven) {
    d >>= 1;
    r++;
  }
  for (final base in [2, 3, 5, 7, 11, 13, 17]) {
    var x = BigInt.from(base).modPow(d, n);
    if (x == BigInt.one || x == n - BigInt.one) continue;
    var composite = true;
    for (var i = 1; i < r; i++) {
      x = (x * x) % n;
      if (x == n - BigInt.one) {
        composite = false;
        break;
      }
    }
    if (composite) return false;
  }
  return true;
}

Uint8List _encodeDerLength(int length) {
  if (length < 128) return Uint8List.fromList([length]);
  final bytes = <int>[];
  var v = length;
  while (v > 0) {
    bytes.insert(0, v & 0xff);
    v >>= 8;
  }
  return Uint8List.fromList([0x80 | bytes.length, ...bytes]);
}

Uint8List _wrapDer(int tag, List<int> content) =>
    Uint8List.fromList([tag, ..._encodeDerLength(content.length), ...content]);

Uint8List _encodeDerInteger(BigInt value) {
  final raw = <int>[];
  var v = value;
  while (v > BigInt.zero) {
    raw.insert(0, (v & BigInt.from(0xff)).toInt());
    v >>= 8;
  }
  if (raw.isEmpty) raw.add(0);
  if ((raw.first & 0x80) != 0) raw.insert(0, 0);
  return _wrapDer(0x02, raw);
}

String _encodePkcs1Pem(BigInt n, BigInt e) {
  final seq = _wrapDer(0x30, [..._encodeDerInteger(n), ..._encodeDerInteger(e)]);
  final b64 = base64Encode(seq);
  return '-----BEGIN RSA PUBLIC KEY-----\n$b64\n-----END RSA PUBLIC KEY-----';
}

String _encodeSpkiPem(BigInt n, BigInt e) {
  final pkcs1 = _wrapDer(0x30, [..._encodeDerInteger(n), ..._encodeDerInteger(e)]);
  // rsaEncryption OID 1.2.840.113549.1.1.1 + NULL
  final algId = _wrapDer(0x30, [
    0x06,
    0x09,
    0x2a,
    0x86,
    0x48,
    0x86,
    0xf7,
    0x0d,
    0x01,
    0x01,
    0x01,
    0x05,
    0x00,
  ]);
  final bitString = _wrapDer(0x03, [0x00, ...pkcs1]);
  final spki = _wrapDer(0x30, [...algId, ...bitString]);
  final b64 = base64Encode(spki);
  return '-----BEGIN PUBLIC KEY-----\n$b64\n-----END PUBLIC KEY-----';
}

List<int> _pkcs1Decrypt(Uint8List cipher, BigInt d, BigInt n, int modulusLen) {
  var c = BigInt.zero;
  for (final byte in cipher) {
    c = (c << 8) | BigInt.from(byte);
  }
  final m = c.modPow(d, n);
  final padded = Uint8List(modulusLen);
  var tmp = m;
  for (var i = modulusLen - 1; i >= 0; i--) {
    padded[i] = (tmp & BigInt.from(0xff)).toInt();
    tmp >>= 8;
  }
  expect(padded[0], 0x00);
  expect(padded[1], 0x02);
  var sep = 2;
  while (sep < padded.length && padded[sep] != 0x00) {
    expect(padded[sep], isNonZero);
    sep++;
  }
  expect(sep, greaterThanOrEqualTo(10)); // at least 8 PS bytes
  expect(sep, lessThan(padded.length));
  return padded.sublist(sep + 1);
}

class _PasswordAuthFakeAdapter implements HttpClientAdapter {
  _PasswordAuthFakeAdapter({required this.spkiPem});

  final String spkiPem;
  final requests = <RequestOptions>[];
  bool triggerSmsRisk = false;
  int loginCode = 0;
  String hash = 'abc123hash';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    String bodyText = '';
    if (body != null) {
      final chunks = await body.toList();
      bodyText = utf8.decode(chunks.expand((e) => e).toList());
    }
    final headers = <String, List<String>>{
      Headers.contentTypeHeader: ['application/json'],
    };
    final url = options.uri.toString();
    final path = options.uri.path;

    if (path == ApiConstants.fingerprint) {
      return _json({'code': 0, 'message': '0', 'data': {'b_3': 'BUVID3_TEST', 'b_4': 'BUVID4_TEST'}}, headers);
    }
    if (url == ApiConstants.passportWebKey || path == '/x/passport-login/web/key') {
      return _json({
        'code': 0,
        'message': '0',
        'data': {'hash': hash, 'key': spkiPem},
      }, headers);
    }
    if (path == '/x/passport-login/captcha') {
      return _json({
        'code': 0,
        'message': '0',
        'data': {
          'type': 'geetest',
          'token': 'captcha_tok_1',
          'geetest': {'gt': 'gt_val_1', 'challenge': 'chl_val_1'},
        },
      }, headers);
    }
    if (path == '/x/passport-login/web/login') {
      final params = Uri.splitQueryString(bodyText);
      expect(params['password'], isNot('plainSecret!'));
      expect(params['token'], 'captcha_tok_1');
      if (loginCode != 0) {
        return _json({'code': loginCode, 'message': 'error', 'data': null}, headers);
      }
      if (triggerSmsRisk) {
        return _json({
          'code': 0,
          'message': '0',
          'data': {
            'status': 2,
            'message': '需要进行安全验证',
            'url':
                'https://passport.bilibili.com/h5-app/passport/risk/verify?tmp_token=tmp_risk_1&request_id=req_id_1',
          },
        }, headers);
      }
      headers[HttpHeaders.setCookieHeader] = [
        'SESSDATA=pw-sess-1; Domain=.bilibili.com; Path=/; Secure; HttpOnly',
        'bili_jct=pw-csrf-1; Domain=.bilibili.com; Path=/; Secure',
        'DedeUserID=123; Domain=.bilibili.com; Path=/; Secure',
      ];
      return _json({
        'code': 0,
        'message': '0',
        'data': {'status': 0, 'refresh_token': 'ref_tok_1'},
      }, headers);
    }
    if (path == '/x/passport-login/web/sms/send') {
      final params = Uri.splitQueryString(bodyText);
      expect(params['cid'], '86');
      expect(params['tel'], '13800138000');
      expect(params['source'], 'main-fe-header');
      expect(params['token'], 'captcha_tok_1');
      expect(params['challenge'], 'chl_val_1');
      expect(params['validate'], 'val_ok');
      expect(params['seccode'], 'val_ok|jordan');
      return _json({
        'code': 0,
        'message': '0',
        'data': {'captcha_key': 'direct_sms_key_1'},
      }, headers);
    }
    if (path == '/x/passport-login/web/login/sms') {
      final params = Uri.splitQueryString(bodyText);
      expect(params['cid'], '86');
      expect(params['tel'], '13800138000');
      expect(params['code'], '123456');
      expect(params['captcha_key'], 'direct_sms_key_1');
      expect(params['keep'], '0');
      headers[HttpHeaders.setCookieHeader] = [
        'SESSDATA=sms-sess-1; Domain=.bilibili.com; Path=/; Secure; HttpOnly',
        'bili_jct=sms-csrf-1; Domain=.bilibili.com; Path=/; Secure',
        'DedeUserID=123; Domain=.bilibili.com; Path=/; Secure',
      ];
      return _json({
        'code': 0,
        'message': '0',
        'data': {'status': 0, 'refresh_token': 'sms_ref_tok_1'},
      }, headers);
    }
    if (path == '/x/safecenter/user/info') {
      return _json({
        'code': 0,
        'message': '0',
        'data': {
          'account_info': {'hide_tel': '138****8000'},
        },
      }, headers);
    }
    if (path == '/x/safecenter/common/sms/send') {
      return _json({
        'code': 0,
        'message': '0',
        'data': {'captcha_key': 'sms_cap_key_1'},
      }, headers);
    }
    if (path == '/x/safecenter/login/tel/verify') {
      final params = Uri.splitQueryString(bodyText);
      expect(params['code'], '654321');
      expect(params['captcha_key'], 'sms_cap_key_1');
      return _json({
        'code': 0,
        'message': '0',
        'data': {'code': 'exchange_code_1'},
      }, headers);
    }
    if (path == '/x/passport-login/web/exchange_cookie') {
      headers[HttpHeaders.setCookieHeader] = [
        'SESSDATA=pw-sms-sess; Domain=.bilibili.com; Path=/; Secure; HttpOnly',
        'bili_jct=pw-sms-csrf; Domain=.bilibili.com; Path=/; Secure',
        'DedeUserID=123; Domain=.bilibili.com; Path=/; Secure',
      ];
      return _json({'code': 0, 'message': '0', 'data': {}}, headers);
    }
    if (path == ApiConstants.navigation) {
      final cookie = options.headers[HttpHeaders.cookieHeader]?.toString() ?? '';
      final ok =
          cookie.contains('SESSDATA=pw-sess-1') ||
          cookie.contains('SESSDATA=pw-sms-sess') ||
          cookie.contains('SESSDATA=sms-sess-1');
      const wbi = {
        'img_url':
            'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
        'sub_url':
            'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
      };
      return _json({
        'code': ok ? 0 : -101,
        'message': ok ? '0' : '未登录',
        'data': ok
            ? {...accountFixture, 'wbi_img': wbi}
            : {'isLogin': false, 'wbi_img': wbi},
      }, headers);
    }
    throw StateError('Unexpected path in fake adapter: $path');
  }

  ResponseBody _json(Map<String, Object?> payload, Map<String, List<String>> headers) =>
      ResponseBody.fromString(jsonEncode(payload), 200, headers: headers);

  @override
  void close({bool force = false}) {}
}

void main() {
  final rsa = _buildTestRsaKeypair();
  final spkiPem = _encodeSpkiPem(rsa.n, rsa.e);
  final pkcs1Pem = _encodePkcs1Pem(rsa.n, rsa.e);

  group('RSA public key parsing & PKCS#1 v1.5 encryption', () {
    test('parses SPKI and PKCS#1 PEM keys and decrypts PKCS#1 v1.5 ciphertext', () {
      final parsedSpki = parseRsaPublicKeyFromPem(spkiPem);
      final parsedPkcs1 = parseRsaPublicKeyFromPem(pkcs1Pem);
      expect(parsedSpki.modulus, rsa.n);
      expect(parsedSpki.exponent, rsa.e);
      expect(parsedPkcs1.modulus, rsa.n);
      expect(parsedPkcs1.exponent, rsa.e);

      const plaintext = 'hash123_mySecretPassword!';
      final modLen = (rsa.n.bitLength + 7) >> 3;
      for (final pem in [spkiPem, pkcs1Pem]) {
        final b64 = rsaEncryptPkcs1v15(plaintext, pem);
        final rawCipher = base64Decode(b64);
        expect(rawCipher.length, modLen);
        final decrypted = _pkcs1Decrypt(rawCipher, rsa.d, rsa.n, modLen);
        expect(utf8.decode(decrypted), plaintext);
      }
    });

    test('throws FormatException on invalid PEM input', () {
      expect(
        () => parseRsaPublicKeyFromPem('not a valid pem'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('LoopbackGeetestBridge', () {
    test('validates nonce, serves Geetest HTML, and resolves on valid POST callback', () async {
      var broughtToFront = false;
      final bridge = LoopbackGeetestBridge(
        onCallbackReceived: () => broughtToFront = true,
      );
      final uri = await bridge.start(gt: 'gt_alpha', challenge: 'chal_beta');
      expect(uri.host, '127.0.0.1');
      final port = bridge.port!;
      final nonce = bridge.nonce!;
      expect(nonce.length, 32);

      final httpClient = HttpClient();
      try {
        // Missing / bad nonce rejected with 403
        final badReq = await httpClient.getUrl(Uri.parse('http://127.0.0.1:$port/captcha?nonce=wrong'));
        final badResp = await badReq.close();
        await badResp.drain<void>();
        expect(badResp.statusCode, HttpStatus.forbidden);

        // Valid GET /captcha returns HTML containing gt, challenge, and nonce
        final okReq = await httpClient.getUrl(uri);
        final okResp = await okReq.close();
        final html = await utf8.decodeStream(okResp);
        expect(okResp.statusCode, HttpStatus.ok);
        expect(html, contains('gt_alpha'));
        expect(html, contains('chal_beta'));
        expect(html, contains(nonce));

        // Bad nonce POST /callback -> 403
        final badCbReq = await httpClient.postUrl(Uri.parse('http://127.0.0.1:$port/callback'));
        badCbReq.headers.contentType = ContentType.json;
        badCbReq.write(jsonEncode({'nonce': 'wrong', 'challenge': 'c', 'validate': 'v', 'seccode': 's'}));
        final badCbResp = await badCbReq.close();
        await badCbResp.drain<void>();
        expect(badCbResp.statusCode, HttpStatus.forbidden);

        // Missing validate -> 400
        final incompleteReq = await httpClient.postUrl(Uri.parse('http://127.0.0.1:$port/callback'));
        incompleteReq.headers.contentType = ContentType.json;
        incompleteReq.write(jsonEncode({'nonce': nonce, 'challenge': 'c', 'validate': '', 'seccode': 's'}));
        final incompleteResp = await incompleteReq.close();
        await incompleteResp.drain<void>();
        expect(incompleteResp.statusCode, HttpStatus.badRequest);

        // Valid callback resolves future, calls callback, and closes port
        final cbReq = await httpClient.postUrl(Uri.parse('http://127.0.0.1:$port/callback'));
        cbReq.headers.contentType = ContentType.json;
        cbReq.write(jsonEncode({
          'nonce': nonce,
          'challenge': 'chal_done',
          'validate': 'val_done',
          'seccode': 'val_done|jordan',
        }));
        final cbResp = await cbReq.close();
        await cbResp.drain<void>();
        expect(cbResp.statusCode, HttpStatus.ok);

        final result = await bridge.future;
        expect(result.challenge, 'chal_done');
        expect(result.validate, 'val_done');
        expect(result.seccode, 'val_done|jordan');
        expect(broughtToFront, isTrue);

        // Port must be released immediately after callback
        await expectLater(
          () => Socket.connect('127.0.0.1', port),
          throwsA(isA<SocketException>()),
        );
      } finally {
        httpClient.close(force: true);
        await bridge.close();
      }
    });

    test('cancel completes future with GeetestCancelledException and releases port', () async {
      final bridge = LoopbackGeetestBridge();
      await bridge.start(gt: 'g', challenge: 'c');
      final port = bridge.port!;
      final cancelFuture = expectLater(
        bridge.future,
        throwsA(isA<GeetestCancelledException>()),
      );
      await bridge.cancel();
      await cancelFuture;
      await expectLater(
        () => Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('PasswordAuthService', () {
    late _PasswordAuthFakeAdapter adapter;
    late CookieJar jar;
    late BiliDioClient client;
    late PasswordAuthService service;

    setUp(() {
      adapter = _PasswordAuthFakeAdapter(spkiPem: spkiPem);
      jar = CookieJar();
      client = BiliDioClient(cookies: CookieService(jar), adapter: adapter);
      service = PasswordAuthService(
        client,
        adapterFactory: () => adapter,
        launchBrowser: (_) async {},
      );
    });

    tearDown(() {
      service.dispose();
      client.close();
    });

    test('prepareLogin ensures buvid3 and fetches web key + captcha challenge', () async {
      final prep = await service.prepareLogin();
      expect(prep.rsaKey.hash, 'abc123hash');
      expect(prep.rsaKey.pem, spkiPem);
      expect(prep.captcha.token, 'captcha_tok_1');
      expect(prep.captcha.gt, 'gt_val_1');
      expect(prep.captcha.challenge, 'chl_val_1');
      expect(await client.cookies.read('buvid3'), 'BUVID3_TEST');
    });

    test('submitPasswordLogin status=0 encrypts password and commits Account + cookies', () async {
      final prep = await service.prepareLogin();
      final outcome = await service.submitPasswordLogin(
        username: 'user@example.com',
        password: 'plainSecret!',
        rsaKey: prep.rsaKey,
        captchaToken: prep.captcha.token,
        geetest: const GeetestResult(
          challenge: 'chl_val_1',
          validate: 'val_ok',
          seccode: 'val_ok|jordan',
        ),
      );
      expect(outcome, isA<PasswordLoginSuccess>());
      final success = outcome as PasswordLoginSuccess;
      expect(success.account.mid, 123);
      expect(success.account.name, '测试用户');
      expect(await client.cookies.read('SESSDATA'), 'pw-sess-1');
      expect(await client.cookies.read('bili_jct'), 'pw-csrf-1');
    });

    test('submitPasswordLogin status=2 handles SMS risk flow and commits cookies', () async {
      adapter.triggerSmsRisk = true;
      final prep = await service.prepareLogin();
      final outcome = await service.submitPasswordLogin(
        username: '13800138000',
        password: 'plainSecret!',
        rsaKey: prep.rsaKey,
        captchaToken: prep.captcha.token,
        geetest: const GeetestResult(
          challenge: 'chl_val_1',
          validate: 'val_ok',
          seccode: 'val_ok|jordan',
        ),
      );
      expect(outcome, isA<PasswordLoginNeedsSms>());
      final sms = outcome as PasswordLoginNeedsSms;
      expect(sms.risk.maskedPhone, '138****8000');
      expect(sms.risk.tmpToken, 'tmp_risk_1');

      final captchaKey = await service.sendRiskSms(risk: sms.risk);
      expect(captchaKey, 'sms_cap_key_1');

      final account = await service.verifyRiskSms(
        risk: sms.risk,
        smsCode: '654321',
        captchaKey: captchaKey,
      );
      expect(account.mid, 123);
      expect(await client.cookies.read('SESSDATA'), 'pw-sms-sess');
    });

    test('mapPasswordLoginError returns clear localized messages for known codes', () {
      expect(mapPasswordLoginError(1002, null), contains('手机号格式不正确'));
      expect(mapPasswordLoginError(1003, null), contains('验证码已过期'));
      expect(mapPasswordLoginError(1006, null), contains('未绑定'));
      expect(mapPasswordLoginError(1007, null), contains('验证码错误'));
      expect(mapPasswordLoginError(86203, null), contains('频繁'));
      expect(mapPasswordLoginError(-629, null), contains('账号或密码错误'));
      expect(mapPasswordLoginError(-105, null), contains('人机验证无效'));
      expect(mapPasswordLoginError(-653, null), contains('格式无效'));
      expect(mapPasswordLoginError(-662, null), contains('登录校验已超时'));
      expect(mapPasswordLoginError(-400, null), contains('请求参数异常'));
      expect(mapPasswordLoginError(-2100, null), contains('安全验证'));
      expect(mapPasswordLoginError(-999, '自定义错误'), '自定义错误');
    });

    test('ensureBuvid writes buvid3 and buvid4 into cookies and fetchGeetestChallenge uses main-fe-header', () async {
      final challenge = await service.fetchGeetestChallenge();
      expect(challenge.token, 'captcha_tok_1');
      expect(challenge.gt, 'gt_val_1');
      expect(challenge.challenge, 'chl_val_1');
      expect(await client.cookies.read('buvid3'), 'BUVID3_TEST');
      expect(await client.cookies.read('buvid4'), 'BUVID4_TEST');
      final req = adapter.requests.firstWhere(
        (r) => r.uri.path == '/x/passport-login/captcha',
      );
      expect(req.uri.queryParameters['ad_type'], 'geetest');
      expect(req.uri.queryParameters['source'], 'main-fe-header');
    });

    test('SMS send + loginWithSms commits cookies and refresh_token', () async {
      final challenge = await service.fetchGeetestChallenge();
      final captchaKey = await service.sendSmsCode(
        cid: 86,
        tel: '13800138000',
        captchaToken: challenge.token,
        geetest: const GeetestResult(
          challenge: 'chl_val_1',
          validate: 'val_ok',
          seccode: 'val_ok|jordan',
        ),
      );
      expect(captchaKey, 'direct_sms_key_1');

      final outcome = await service.loginWithSms(
        cid: 86,
        tel: '13800138000',
        code: '123456',
        captchaKey: captchaKey,
      );
      expect(outcome, isA<PasswordLoginSuccess>());
      final success = outcome as PasswordLoginSuccess;
      expect(success.refreshToken, 'sms_ref_tok_1');
      expect(await client.cookies.read('SESSDATA'), 'sms-sess-1');
      expect(await client.cookies.readRefreshToken(), 'sms_ref_tok_1');

      await client.cookies.clearSession();
      expect(await client.cookies.readRefreshToken(), isNull);
    });
  });

  group('CaptchaLocalServer', () {
    test('serves no-store /captcha.html with nonce check and resolves via webMessage or callback', () async {
      final server = CaptchaLocalServer.isolated();
      try {
        final handle = await server.startChallenge(
          gt: 'gt_local_1',
          challenge: 'ch_local_1',
        );
        expect(handle.uri.host, '127.0.0.1');
        expect(handle.uri.path, '/captcha.html');

        final httpClient = HttpClient();
        try {
          final bad = await httpClient.getUrl(
            Uri.parse('http://127.0.0.1:${server.port}/captcha.html?nonce=bad'),
          );
          final badResp = await bad.close();
          await badResp.drain<void>();
          expect(badResp.statusCode, HttpStatus.forbidden);

          final ok = await httpClient.getUrl(handle.uri);
          final okResp = await ok.close();
          final html = await utf8.decodeStream(okResp);
          expect(okResp.statusCode, HttpStatus.ok);
          expect(okResp.headers.value('cache-control'), contains('no-store'));
          expect(html, contains('gt.0.4.9.js'));
          expect(html, contains('https: true'));
          expect(html, contains('postCallback'));
          expect(html, contains('gt_local_1'));
          expect(html, contains('ch_local_1'));
          expect(html, contains(handle.nonce));
        } finally {
          httpClient.close(force: true);
        }

        // Wrong nonce webMessage is ignored cleanly
        expect(
          server.handleWebMessage({
            'type': 'success',
            'nonce': 'wrong',
            'challenge': 'c',
            'validate': 'v',
            'seccode': 's',
          }),
          isFalse,
        );

        // Matching nonce webMessage resolves handle.future immediately
        expect(
          server.handleWebMessage({
            'type': 'success',
            'nonce': handle.nonce,
            'challenge': 'ch_msg',
            'validate': 'val_msg',
            'seccode': 'sec_msg',
          }),
          isTrue,
        );
        final res = await handle.future;
        expect(res.challenge, 'ch_msg');
        expect(res.validate, 'val_msg');
        expect(res.seccode, 'sec_msg');
        // Matching nonce webMessage close carries widget_closed reason
        final closeHandle = await server.startChallenge(
          gt: 'gt_local_2',
          challenge: 'ch_local_2',
        );
        final closeExpect = expectLater(
          closeHandle.future,
          throwsA(
            isA<GeetestCancelledException>().having(
              (e) => e.reason,
              'reason',
              'widget_closed',
            ),
          ),
        );
        expect(
          server.handleWebMessage({
            'type': 'close',
            'nonce': closeHandle.nonce,
          }),
          isTrue,
        );
        await closeExpect;
      } finally {
        await server.shutdown();
      }
    });
  });
}
