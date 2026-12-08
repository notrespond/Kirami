import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/auth/qr_login_controller.dart';
import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const accountFixture = {
  'isLogin': true,
  'mid': 123,
  'uname': '测试用户',
  'face': 'https://i0.hdslb.com/test.png',
  'vip': {'type': 2, 'status': 1, 'due_date': 1798761600000},
};

class AuthAdapter implements HttpClientAdapter {
  final codes = <int>[86101];
  final requests = <RequestOptions>[];
  bool loginCookies = true;
  bool authenticated = false;
  bool fail = false;
  Completer<void>? gate;
  int generating = 0;
  int polls = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    if (gate != null) await gate!.future;
    if (fail) {
      throw DioException.connectionTimeout(
        requestOptions: options,
        timeout: const Duration(seconds: 1),
      );
    }
    final path = options.uri.path;
    final headers = <String, List<String>>{
      Headers.contentTypeHeader: ['application/json'],
    };
    Map<String, Object?> data;
    var code = 0;
    if (path.endsWith('/generate')) {
      generating++;
      data = {
        'url':
            'https://account.bilibili.com/h5/account-h5/auth/scan-web?qrcode_key=test-$generating',
        'qrcode_key': 'test-$generating',
      };
    } else if (path.endsWith('/poll')) {
      polls++;
      final status = codes.length > 1 ? codes.removeAt(0) : codes.single;
      data = {'code': status, 'message': 'status'};
      if (status == 0 && loginCookies) {
        headers[HttpHeaders.setCookieHeader] = [
          'SESSDATA=test-session; Domain=.bilibili.com; Path=/; Secure; HttpOnly',
          'bili_jct=test-csrf; Domain=.bilibili.com; Path=/; Secure',
          'DedeUserID=123; Domain=.bilibili.com; Path=/; Secure',
        ];
      }
    } else if (path == ApiConstants.navigation) {
      final hasSession =
          options.headers[HttpHeaders.cookieHeader]?.toString().contains(
            'SESSDATA=test-session',
          ) ??
          false;
      data = hasSession || authenticated ? accountFixture : {'isLogin': false};
      code = data['isLogin'] == true ? 0 : -101;
    } else {
      throw StateError('Unexpected test request: $path');
    }
    return ResponseBody.fromString(
      jsonEncode({'code': code, 'message': 'test', 'data': data}),
      200,
      headers: headers,
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Condition timed out');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  late Directory directory;
  late CookieService cookies;
  late BiliDioClient client;
  late AuthAdapter adapter;
  late AuthService auth;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bilipure-auth-test-');
    cookies = await CookieService.create(directory: directory);
    adapter = AuthAdapter();
    client = BiliDioClient(cookies: cookies, adapter: adapter);
    auth = AuthService(client, adapterFactory: () => adapter);
  });
  tearDown(() async {
    client.close();
    await directory.delete(recursive: true);
  });

  test('anonymous nav is a logged-out account, not a network error', () async {
    expect(await auth.account(), isNull);
    adapter.authenticated = true;
    final account = await auth.account();
    expect(account!.name, '测试用户');
    expect(account.vip.label, '年度大会员');
    expect(account.vip.expiresAt!.year, 2027);
    expect(VipInfo.fromJson({'type': 2, 'status': 0}).label, '未开通大会员');
    expect(
      () => Account.fromNavigation({'isLogin': true}),
      throwsFormatException,
    );
  });

  test(
    'real HTTP sequence collects Set-Cookie, verifies and persists once',
    () async {
      adapter.codes
        ..clear()
        ..addAll([86101, 86090, 0]);
      final seen = <QrStatus>[];
      Account? signedIn;
      final controller = QrLoginController(
        auth: auth,
        pollInterval: const Duration(milliseconds: 2),
        onAuthenticated: (account) => signedIn = account,
      );
      controller.addListener(() => seen.add(controller.status));
      addTearDown(controller.dispose);
      await controller.start();
      await waitUntil(() => controller.status == QrStatus.success);
      expect(
        seen,
        containsAllInOrder([
          QrStatus.waiting,
          QrStatus.scanned,
          QrStatus.verifying,
          QrStatus.success,
        ]),
      );
      expect(adapter.polls, 3);
      expect(signedIn!.mid, 123);
      final restored = await CookieService.create(directory: directory);
      expect(await restored.read('SESSDATA'), 'test-session');
      expect(await restored.read('bili_jct'), 'test-csrf');
      expect(
        (await restored.sessionCookies())
            .singleWhere((c) => c.name == 'SESSDATA')
            .httpOnly,
        isTrue,
      );
      for (final request in adapter.requests) {
        expect(request.headers['Referer'], ApiConstants.referer);
        expect(request.headers['User-Agent'], ApiConstants.userAgent);
      }
    },
  );

  test('expired QR stops polling and refresh creates a new QR', () async {
    adapter.codes
      ..clear()
      ..add(86038);
    final controller = QrLoginController(
      auth: auth,
      pollInterval: const Duration(milliseconds: 2),
      onAuthenticated: (_) => fail('No successful login'),
    );
    addTearDown(controller.dispose);
    await controller.start();
    final old = controller.qr!.key;
    await waitUntil(() => controller.status == QrStatus.expired);
    final polls = adapter.polls;
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(adapter.polls, polls);
    adapter.codes
      ..clear()
      ..add(86101);
    await controller.start();
    expect(controller.qr!.key, isNot(old));
  });

  test(
    'success without cookies preserves existing logged-in session',
    () async {
      await cookies.replaceSession([
        Cookie('SESSDATA', 'old'),
        Cookie('bili_jct', 'old-csrf'),
      ]);
      adapter.codes
        ..clear()
        ..add(0);
      adapter.loginCookies = false;
      final controller = QrLoginController(
        auth: auth,
        pollInterval: const Duration(milliseconds: 2),
        onAuthenticated: (_) => fail('Missing cookies must fail'),
      );
      addTearDown(controller.dispose);
      await controller.start();
      await waitUntil(() => controller.status == QrStatus.error);
      expect(controller.error, isA<FormatException>());
      expect(await cookies.read('SESSDATA'), 'old');
    },
  );

  test(
    'closing modal rejects a late generate response and never polls',
    () async {
      adapter.gate = Completer<void>();
      var notified = 0;
      final controller = QrLoginController(
        auth: auth,
        pollInterval: const Duration(milliseconds: 2),
        onAuthenticated: (_) => fail('Disposed login'),
      );
      controller.addListener(() => notified++);
      final starting = controller.start();
      await waitUntil(() => adapter.requests.isNotEmpty);
      controller.dispose();
      final count = notified;
      adapter.gate!.complete();
      await starting;
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(notified, count);
      expect(adapter.polls, 0);
      expect(await cookies.read('SESSDATA'), isNull);
    },
  );

  test('only one poll is in flight and closing rejects late success', () async {
    await cookies.replaceSession([
      Cookie('SESSDATA', 'old'),
      Cookie('bili_jct', 'old-csrf'),
    ]);
    adapter.codes
      ..clear()
      ..add(0);
    final controller = QrLoginController(
      auth: auth,
      pollInterval: const Duration(milliseconds: 2),
      onAuthenticated: (_) => fail('Cancelled login must not commit'),
    );
    await controller.start();
    adapter.gate = Completer<void>();
    await waitUntil(
      () => adapter.requests.any((r) => r.uri.path.endsWith('/poll')),
    );
    final requests = adapter.requests.length;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(adapter.requests, hasLength(requests));
    controller.dispose();
    adapter.gate!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(await cookies.read('SESSDATA'), 'old');
  });

  test('local QR deadline expires without another network poll', () async {
    var time = DateTime.now();
    final controller = QrLoginController(
      auth: auth,
      now: () => time,
      pollInterval: const Duration(milliseconds: 2),
      onAuthenticated: (_) => fail('Expired QR'),
    );
    addTearDown(controller.dispose);
    await controller.start();
    time = controller.qr!.expiresAt.add(const Duration(seconds: 1));
    await waitUntil(() => controller.status == QrStatus.expired);
    expect(adapter.polls, 0);
  });

  test('stalled QR request times out, cancels and can be retried', () async {
    adapter.gate = Completer<void>();
    final controller = QrLoginController(
      auth: auth,
      requestTimeout: const Duration(milliseconds: 15),
      onAuthenticated: (_) => fail('Stalled request must not authenticate'),
    );
    addTearDown(controller.dispose);
    await controller.start();
    expect(controller.status, QrStatus.error);
    expect(controller.error, isA<TimeoutException>());
    adapter.gate!.complete();
    adapter.gate = null;
    await controller.start();
    expect(controller.status, QrStatus.waiting);
    expect(controller.hasValidQr, isTrue);
  });

  test(
    'network failure is visible and retry starts a fresh generation',
    () async {
      adapter.fail = true;
      final controller = QrLoginController(
        auth: auth,
        pollInterval: const Duration(milliseconds: 2),
        onAuthenticated: (_) {},
      );
      addTearDown(controller.dispose);
      await controller.start();
      expect(controller.status, QrStatus.error);
      adapter.fail = false;
      await controller.start();
      expect(controller.status, QrStatus.waiting);
      expect(controller.error, isNull);
    },
  );

  test(
    'unknown poll business code is surfaced without replacing cookies',
    () async {
      adapter.codes
        ..clear()
        ..add(-412);
      final session = await auth.generate(CancelToken());
      addTearDown(session.close);
      await expectLater(
        auth.poll(session, CancelToken()),
        throwsA(isA<BiliApiException>()),
      );
      expect(await cookies.sessionCookies(), isEmpty);
    },
  );

  test(
    'clearing a session persists logout while preserving device identity',
    () async {
      await cookies.saveBuvid3('test-buvid');
      await cookies.replaceSession([
        Cookie('SESSDATA', 'session'),
        Cookie('bili_jct', 'csrf'),
        Cookie('sid', 'legacy'),
      ]);
      await cookies.replaceSession([
        Cookie('SESSDATA', 'new-session'),
        Cookie('bili_jct', 'new-csrf'),
      ]);
      expect(await cookies.read('sid'), isNull);
      await cookies.clearSession();
      final restored = await CookieService.create(directory: directory);
      expect(await restored.sessionCookies(), isEmpty);
      expect(await restored.read('buvid3'), 'test-buvid');
      expect(
        await restored.headersFor(Uri.https('unrelated.example')),
        isEmpty,
      );
    },
  );
}
