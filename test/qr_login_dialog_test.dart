import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/auth/password_auth_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/ui/pages/vip/captcha_overlay.dart';
import 'package:bilipure/ui/pages/vip/password_login_panel.dart';
import 'package:bilipure/ui/pages/vip/qr_login_dialog.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import 'auth_test.dart' show AuthAdapter;

class _RealHttpOverrides extends HttpOverrides {}

class _FakeCaptchaWebviewBackend implements CaptchaWebviewBackend {
  _FakeCaptchaWebviewBackend({this.failInitialize = false});

  final bool failInitialize;
  final messageCtrl = StreamController<dynamic>.broadcast();
  final loadingCtrl = StreamController<LoadingState>.broadcast();

  int initializeCalls = 0;
  int disposeCalls = 0;
  Color? backgroundColor;
  String? loadedUrl;

  @override
  Stream<dynamic> get webMessage => messageCtrl.stream;

  @override
  Stream<LoadingState> get loadingState => loadingCtrl.stream;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (failInitialize) {
      throw PlatformException(code: 'runtime_missing', message: 'missing');
    }
  }

  @override
  Future<void> setBackgroundColor(Color color) async {
    backgroundColor = color;
  }

  @override
  Future<void> setPopupWindowPolicy(WebviewPopupWindowPolicy policy) async {}

  @override
  Future<void> loadUrl(String url) async {
    loadedUrl = url;
  }

  @override
  Widget buildWidget() => const ColoredBox(
    key: Key('fake-captcha-webview'),
    color: Colors.transparent,
  );

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await messageCtrl.close();
    await loadingCtrl.close();
  }
}

class _FakePasswordAuthService extends PasswordAuthService {
  _FakePasswordAuthService(super.client);

  bool returnSmsRisk = false;
  int openBrowserCount = 0;
  Uri? lastOpenedUri;
  PasswordAuthException? nextLoginError;
  String? lastSmsTel;
  String? lastSmsCode;

  @override
  Future<CaptchaChallenge> fetchGeetestChallenge({
    Object? cancelToken,
  }) async => const CaptchaChallenge(
    token: 'tok_widget',
    gt: 'gt_widget',
    challenge: 'chal_widget',
  );

  @override
  Future<RsaKeyInfo> fetchRsaKey({Object? cancelToken}) async =>
      const RsaKeyInfo(hash: 'h', pem: 'unused');

  @override
  Future<String> sendSmsCode({
    int cid = 86,
    required String tel,
    required String captchaToken,
    required GeetestResult geetest,
    Object? cancelToken,
  }) async {
    lastSmsTel = tel;
    return 'sms_login_key_1';
  }

  @override
  Future<PasswordLoginOutcome> loginWithSms({
    int cid = 86,
    required String tel,
    required String code,
    required String captchaKey,
    Object? cancelToken,
  }) async {
    lastSmsTel = tel;
    lastSmsCode = code;
    if (nextLoginError != null) throw nextLoginError!;
    return const PasswordLoginSuccess(
      account: Account(
        mid: 123,
        name: '短信直登用户',
        avatarUrl: 'https://i0.hdslb.com/test.png',
        vip: VipInfo(type: 2, status: 1),
      ),
      refreshToken: 'sms_ref_1',
    );
  }

  @override
  Future<void> openCaptchaInBrowser(Uri captchaUri) async {
    openBrowserCount++;
    lastOpenedUri = captchaUri;
  }

  @override
  Future<PasswordLoginOutcome> submitPasswordLogin({
    required String username,
    required String password,
    required RsaKeyInfo rsaKey,
    required String captchaToken,
    required GeetestResult geetest,
    Object? cancelToken,
  }) async {
    if (nextLoginError != null) {
      throw nextLoginError!;
    }
    if (returnSmsRisk) {
      return const PasswordLoginNeedsSms(
        risk: SmsRiskContext(
          tmpToken: 'tmp_w_1',
          requestId: 'req_w_1',
          goUrl: 'https://passport.bilibili.com',
          maskedPhone: '139****9000',
        ),
      );
    }
    return const PasswordLoginSuccess(
      account: Account(
        mid: 123,
        name: '桌面测试用户',
        avatarUrl: 'https://i0.hdslb.com/test.png',
        vip: VipInfo(type: 2, status: 1),
      ),
    );
  }

  @override
  Future<String> sendRiskSms({
    required SmsRiskContext risk,
    Object? cancelToken,
  }) async => 'sms_key_w_1';

  @override
  Future<Account> verifyRiskSms({
    required SmsRiskContext risk,
    required String smsCode,
    required String captchaKey,
    Object? cancelToken,
  }) async {
    return const Account(
      mid: 123,
      name: '短信验证用户',
      avatarUrl: 'https://i0.hdslb.com/test.png',
      vip: VipInfo(type: 2, status: 1),
    );
  }
}

void main() {
  late AuthAdapter adapter;
  late BiliDioClient client;
  setUp(() {
    adapter = AuthAdapter();
    client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
  });
  tearDown(() => client.close());

  testWidgets(
    'retry recreates an authentication provider after initial failure',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            authServiceProvider.overrideWith((ref) async {
              attempts++;
              if (attempts == 1) {
                throw StateError('isolated initialization failure');
              }
              return AuthService(client, adapterFactory: () => adapter);
            }),
          ],
          child: const MaterialApp(home: QrLoginDialog()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      await tester.tap(find.text('刷新二维码'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('retry recovers the underlying client initialization too', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          biliClientProvider.overrideWith((ref) async {
            attempts++;
            if (attempts == 1) {
              throw StateError('isolated storage initialization failure');
            }
            return client;
          }),
          authServiceProvider.overrideWith(
            (ref) async => AuthService(
              await ref.watch(biliClientProvider.future),
              adapterFactory: () => adapter,
            ),
          ),
        ],
        child: const MaterialApp(home: QrLoginDialog()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('刷新二维码'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.byType(QrImageView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a polling network error keeps the valid QR visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(
            (ref) async => AuthService(client, adapterFactory: () => adapter),
          ),
        ],
        child: const MaterialApp(home: QrLoginDialog()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    adapter.fail = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.textContaining('网络'), findsOneWidget);
    adapter.fail = false;
    await tester.tap(find.text('刷新二维码'));
    await tester.pumpAndSettle();
    expect(find.text('等待扫码 · 二维码约 3 分钟内有效'), findsOneWidget);
    expect(adapter.generating, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stalled initialization times out and enables refresh', (
    tester,
  ) async {
    final pending = Completer<AuthService>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith((ref) => pending.future)],
        child: const MaterialApp(home: QrLoginDialog()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();
    final refresh = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '刷新二维码'),
    );
    expect(refresh.onPressed, isNotNull);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'refresh replaces a client provider that stayed loading past the deadline',
    (tester) async {
      final pending = Completer<BiliDioClient>();
      var attempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            biliClientProvider.overrideWith((ref) {
              attempts++;
              return attempts == 1 ? pending.future : Future.value(client);
            }),
            authServiceProvider.overrideWith(
              (ref) async => AuthService(
                await ref.watch(biliClientProvider.future),
                adapterFactory: () => adapter,
              ),
            ),
          ],
          child: const MaterialApp(home: QrLoginDialog()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      await tester.tap(find.text('刷新二维码'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  group('Windows desktop password login in QrLoginDialog', () {
    testWidgets('hides password login switcher on non-Windows platforms', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authServiceProvider.overrideWith(
                (ref) async =>
                    AuthService(client, adapterFactory: () => adapter),
              ),
            ],
            child: const MaterialApp(home: QrLoginDialog()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('扫码登录'), findsNothing);
        expect(find.text('密码登录'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets(
      'Windows desktop defaults to QR, exposes 3 tabs, defers IME focus, and supports rapid switches cleanly',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final fakePw = _FakePasswordAuthService(client);
        final server = CaptchaLocalServer.isolated();
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authServiceProvider.overrideWith(
                  (ref) async =>
                      AuthService(client, adapterFactory: () => adapter),
                ),
              ],
              child: MaterialApp(
                home: QrLoginDialog(
                  passwordServiceOverride: fakePw,
                  captchaServerOverride: server,
                  captchaBackendFactoryOverride: () =>
                      _FakeCaptchaWebviewBackend(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('扫码登录'), findsOneWidget);
          expect(find.text('验证码登录'), findsOneWidget);
          expect(find.text('密码登录'), findsOneWidget);
          expect(find.byType(QrImageView), findsOneWidget);

          final qrDialogBox = tester.getSize(find.byType(Dialog));
          final qrContentSize = tester.getSize(find.byType(AnimatedSize));

          // Shrinking from QR (~tall) to SMS/Password (~short) must begin
          // immediately without waiting 200ms for the outgoing tab fade-out.
          await tester.tap(find.text('验证码登录'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.getSize(find.byType(AnimatedSize)).height,
            lessThan(qrContentSize.height),
          );
          await tester.pump(const Duration(milliseconds: 200));

          // Rapid switching across all 3 tabs must not overflow or throw.
          for (final label in ['密码登录', '验证码登录', '扫码登录', '密码登录']) {
            await tester.tap(find.text(label));
            await tester.pump(const Duration(milliseconds: 40));
          }

          // Focus must NOT fire on the very first transition frame (IME safety).
          final accountFieldFinder = find.widgetWithText(TextField, '手机号 / 邮箱');
          EditableText accountEditable() => tester.widget<EditableText>(
            find.descendant(
              of: accountFieldFinder,
              matching: find.byType(EditableText),
            ),
          );
          expect(accountEditable().focusNode.hasFocus, isFalse);

          // Settle past 240ms: focus engages smoothly and QR polling stays paused.
          final pollsWhenLeft = adapter.polls;
          await tester.pump(const Duration(milliseconds: 260));
          await tester.pumpAndSettle();
          expect(accountEditable().focusNode.hasFocus, isTrue);
          expect(find.text('哔哩哔哩密码登录'), findsOneWidget);
          expect(tester.getSize(find.byType(Dialog)).width, qrDialogBox.width);

          // All 3 tab labels keep constant w600 weight (no discrete w500->w600 snap).
          for (final label in ['扫码登录', '验证码登录', '密码登录']) {
            final styleWidget = tester.widget<AnimatedDefaultTextStyle>(
              find.ancestor(
                of: find.descendant(
                  of: find.byKey(const Key('login-mode-switcher')),
                  matching: find.text(label),
                ),
                matching: find.byType(AnimatedDefaultTextStyle),
              ).first,
            );
            expect(styleWidget.style.fontWeight, FontWeight.w600);
          }

          // Morphing from Password -> SMS keeps the same PasswordLoginPanel
          // element mounted while shrinking Row 2 input to reveal 获取验证码.
          final panelElement = tester.element(find.byType(PasswordLoginPanel));
          final pwWidthBefore = tester.getSize(find.byKey(const Key('password-login-password'))).width;
          await tester.tap(find.text('验证码登录'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          final smsWidthMid = tester.getSize(find.byKey(const Key('sms-login-code'))).width;
          expect(panelElement.mounted, isTrue);
          expect(smsWidthMid, lessThan(pwWidthBefore));
          await tester.pumpAndSettle();
          final smsWidthSettled = tester.getSize(find.byKey(const Key('sms-login-code'))).width;
          expect(smsWidthSettled, lessThan(pwWidthBefore));
          expect(smsWidthSettled, lessThan(smsWidthMid));
          expect(find.byKey(const Key('sms-login-send')), findsOneWidget);

          // Switch back to Password for the remainder of the assertions.
          await tester.tap(find.text('密码登录'));
          await tester.pump(const Duration(milliseconds: 260));
          await tester.pumpAndSettle();

          // Wait > 2s (QR poll interval) while on Password tab -> zero new QR polls.
          await tester.pump(const Duration(seconds: 3));
          expect(adapter.polls, pollsWhenLeft);

          await tester.enterText(accountFieldFinder, '13800138000');
          await tester.pump();
          expect(find.byTooltip('清空账号'), findsOneWidget);

          final pwFieldFinder = find.widgetWithText(TextField, '密码');
          expect(tester.widget<TextField>(pwFieldFinder).obscureText, isTrue);
          await tester.tap(find.byTooltip('显示密码'));
          await tester.pump();
          expect(tester.widget<TextField>(pwFieldFinder).obscureText, isFalse);

          await tester.tap(find.byTooltip('清空账号'));
          await tester.pump();
          expect(
            tester.widget<TextField>(accountFieldFinder).controller?.text,
            isEmpty,
          );

          // Switching back to QR resumes polling cleanly.
          await tester.tap(find.text('扫码登录'));
          await tester.pump(const Duration(milliseconds: 260));
          await tester.pump(const Duration(seconds: 3));
          expect(adapter.polls, greaterThan(pollsWhenLeft));
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox());
        } finally {
          await tester.runAsync(server.shutdown);
          fakePw.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'SMS login uses built-in transparent WebView2 overlay, disposes on complete/cancel, and starts 60s countdown',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final fakePw = _FakePasswordAuthService(client);
        final server = CaptchaLocalServer.isolated();
        _FakeCaptchaWebviewBackend? activeBackend;
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                accountProvider.overrideWith(() => _SpyAccountController()),
                authServiceProvider.overrideWith(
                  (ref) async =>
                      AuthService(client, adapterFactory: () => adapter),
                ),
              ],
              child: MaterialApp(
                home: QrLoginDialog(
                  passwordServiceOverride: fakePw,
                  captchaServerOverride: server,
                  captchaBackendFactoryOverride: () {
                    activeBackend = _FakeCaptchaWebviewBackend();
                    return activeBackend!;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('验证码登录'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 280));
          expect(find.text('哔哩哔哩短信登录'), findsOneWidget);

          // Invalid mainland phone number shows localized validation error.
          await tester.enterText(find.byKey(const Key('sms-login-phone')), '123');
          await tester.pump();
          await tester.tap(find.byKey(const Key('sms-login-send')));
          await tester.pump();
          expect(find.text('手机号格式不正确，请核对后重试'), findsOneWidget);

          await tester.enterText(
            find.byKey(const Key('sms-login-phone')),
            '13800138000',
          );
          await tester.pump();

          await tester.runAsync(server.ensureStarted);
          await tester.tap(find.byKey(const Key('sms-login-send')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));

          final backend = activeBackend!;
          expect(backend.initializeCalls, 1);
          expect(backend.backgroundColor, Colors.transparent);
          expect(backend.loadedUrl, contains('http://127.0.0.1:'));
          expect(backend.loadedUrl, contains('/captcha.html'));
          expect(find.byKey(const Key('captcha-host')), findsOneWidget);
          expect(tester.getSize(find.byKey(const Key('captcha-host'))), const Size(386, 418));
          expect(find.byType(BackdropFilter), findsNothing);

          // Clicking outside 386x418 scrim cancels & disposes WebView2 immediately.
          final scrimOrigin = tester.getTopLeft(
            find.byKey(const Key('captcha-overlay-scrim')),
          );
          await tester.tapAt(scrimOrigin + const Offset(16, 100));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(backend.disposeCalls, 1);
          expect(find.byKey(const Key('captcha-host')), findsNothing);

          // Trigger SMS again, verify widget-originated close surfaces a clear
          // error instead of silently resetting, then resolve via postMessage.
          activeBackend = null;
          await tester.tap(find.byKey(const Key('sms-login-send')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          final closedBackend = activeBackend!;
          final closedNonce = Uri.parse(closedBackend.loadedUrl!).queryParameters['nonce']!;
          closedBackend.messageCtrl.add({'type': 'close', 'nonce': closedNonce});
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 260));
          expect(find.text('未完成人机验证或验证窗口已提前关闭，请重试'), findsOneWidget);

          // Trigger SMS again and resolve via WebView2 postMessage.
          activeBackend = null;
          await tester.tap(find.byKey(const Key('sms-login-send')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));

          final secondBackend = activeBackend!;
          final nonce = Uri.parse(secondBackend.loadedUrl!).queryParameters['nonce']!;
          secondBackend.messageCtrl.add({'type': 'ready', 'nonce': nonce});
          await tester.pump(const Duration(milliseconds: 20));
          secondBackend.messageCtrl.add({
            'type': 'success',
            'nonce': nonce,
            'challenge': 'chl_sms',
            'validate': 'val_sms',
            'seccode': 'val_sms|jordan',
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 260));

          expect(secondBackend.disposeCalls, 1);
          expect(find.byKey(const Key('captcha-host')), findsNothing);
          expect(find.text('60s'), findsOneWidget);
          await tester.pump(const Duration(seconds: 2));
          expect(find.text('58s'), findsOneWidget);

          await tester.enterText(
            find.byKey(const Key('sms-login-code')),
            '123456',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('sms-login-submit')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(fakePw.lastSmsTel, '13800138000');
          expect(fakePw.lastSmsCode, '123456');
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        } finally {
          await tester.runAsync(server.shutdown);
          fakePw.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'missing WebView2 runtime falls back to system browser and resolves status=2 risk SMS via /callback',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final fakePw = _FakePasswordAuthService(client)..returnSmsRisk = true;
        final server = CaptchaLocalServer.isolated();
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authServiceProvider.overrideWith(
                  (ref) async =>
                      AuthService(client, adapterFactory: () => adapter),
                ),
              ],
              child: MaterialApp(
                home: QrLoginDialog(
                  passwordServiceOverride: fakePw,
                  captchaServerOverride: server,
                  captchaBackendFactoryOverride: () =>
                      _FakeCaptchaWebviewBackend(failInitialize: true),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('密码登录'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.widgetWithText(TextField, '手机号 / 邮箱'),
            '13800138000',
          );
          await tester.enterText(
            find.widgetWithText(TextField, '密码'),
            'PassWord123!',
          );
          await tester.pump();

          await tester.runAsync(() async {
            await tester.tap(find.byKey(const Key('password-login-submit')));
            for (var i = 0; i < 20 && fakePw.openBrowserCount == 0; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(fakePw.openBrowserCount, 1);
          expect(fakePw.lastOpenedUri, isNotNull);
          expect(fakePw.lastOpenedUri!.host, '127.0.0.1');
          expect(find.text('已在系统浏览器打开人机验证'), findsOneWidget);
          expect(find.byKey(const Key('captcha-fallback-reopen')), findsOneWidget);

          await tester.tap(find.byKey(const Key('captcha-fallback-reopen')));
          await tester.pump();
          expect(fakePw.openBrowserCount, 2);

          // Resolve via POST /callback fallback -> transitions into status=2 SMS view.
          await tester.runAsync(() async {
            final captchaUri = fakePw.lastOpenedUri!;
            final nonce = captchaUri.queryParameters['nonce']!;
            await HttpOverrides.runWithHttpOverrides(() async {
              final httpClient = HttpClient();
              try {
                final req = await httpClient.postUrl(
                  captchaUri.resolve('/callback'),
                );
                req.headers.contentType = ContentType.json;
                req.write(
                  jsonEncode({
                    'nonce': nonce,
                    'challenge': 'chl_w',
                    'validate': 'val_w',
                    'seccode': 'val_w|jordan',
                  }),
                );
                final resp = await req.close();
                expect(resp.statusCode, HttpStatus.ok);
                await resp.drain<void>();
              } finally {
                httpClient.close(force: true);
              }
            }, _RealHttpOverrides());
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.text('需要安全短信验证'), findsOneWidget);
          expect(find.text('验证手机：139****9000'), findsOneWidget);

          await tester.ensureVisible(find.text('获取验证码'));
          await tester.tap(find.text('获取验证码'));
          await tester.pump();
          expect(find.text('60s'), findsOneWidget);

          await tester.pump(const Duration(seconds: 2));
          expect(find.text('58s'), findsOneWidget);

          await tester.ensureVisible(find.text('改用扫码登录'));
          await tester.tap(find.text('改用扫码登录'));
          await tester.pumpAndSettle();
          expect(find.byType(QrImageView), findsOneWidget);

          await tester.pumpWidget(const SizedBox());
        } finally {
          await tester.runAsync(server.shutdown);
          fakePw.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}

class _SpyAccountController extends AccountController {
  @override
  Future<Account?> build() async => null;

  @override
  void authenticated(Account account) {
    state = AsyncData(account);
  }
}
