import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/webview/vip_webview_service.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/ui/pages/vip/vip_checkout_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_windows/webview_windows.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'real QR modal and native HttpOnly WebView cookie synchronization',
    (tester) async {
      final root = Directory(
        'build/phase2-integration-${DateTime.now().millisecondsSinceEpoch}',
      ).absolute;
      await root.create(recursive: true);
      final desktop = DesktopWindow.initialize();
      final cookies = await CookieService.create(directory: root);
      final client = BiliDioClient(cookies: cookies);
      final screenshotKey = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            desktopWindowProvider.overrideWithValue(desktop),
            biliClientProvider.overrideWith((ref) async => client),
          ],
          child: RepaintBoundary(
            key: screenshotKey,
            child: const BiliPureApp(),
          ),
        ),
      );
      desktop.show();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigation-account')));
      await tester.pumpAndSettle();

      Future<void> waitFor(bool Function() condition) async {
        final deadline = DateTime.now().add(const Duration(seconds: 45));
        while (!condition()) {
          if (DateTime.now().isAfter(deadline)) {
            throw StateError('Native integration condition timed out');
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> capture(String name) async {
        const path = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
        if (path.isEmpty) return;
        await tester.pumpAndSettle();
        final boundary =
            screenshotKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$path/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      }

      await waitFor(() => find.text('未登录').evaluate().isNotEmpty);
      await capture('phase2-logged-out');
      await tester.tap(find.byKey(const Key('login-button')));
      await tester.pumpAndSettle();
      await waitFor(
        () => find.text('等待扫码 · 二维码约 3 分钟内有效').evaluate().isNotEmpty,
      );
      await capture('phase2-real-qr');
      await tester.tap(find.byTooltip('关闭登录'));
      await tester.pumpAndSettle();
      expect(find.text('哔哩哔哩扫码登录'), findsNothing);
      expect(await cookies.sessionCookies(), isEmpty);

      // Separate synthetic session only inside this isolated WebView profile;
      // no real user's login is read, printed or replaced.
      await VipWebviewService.initialize(supportDirectory: root);
      await cookies.replaceSession([
        Cookie('SESSDATA', 'isolated-test-only')..httpOnly = true,
        Cookie('bili_jct', 'isolated-csrf-test-only')..httpOnly = false,
      ]);
      await VipWebviewService.sync(cookies);
      final profile = await VipWebviewService.initialize();
      final metadata = await VipWebviewService.channel.invokeListMethod<Map>(
        'cookieMetadata',
        {'profile': profile},
      );
      final session = metadata!.singleWhere(
        (cookie) => cookie['name'] == 'SESSDATA',
      );
      expect(session['httpOnly'], isTrue);
      expect(session['secure'], isTrue);
      expect(
        metadata.singleWhere(
          (cookie) => cookie['name'] == 'bili_jct',
        )['httpOnly'],
        isFalse,
      );

      final controller = WebviewController();
      await controller.initialize();
      var completed = false;
      Object? pageError;
      final loading = controller.loadingState.listen(
        (state) => completed = state == LoadingState.navigationCompleted,
      );
      final errors = controller.onLoadError.listen(
        (value) => pageError = value,
      );
      final probeDirectory = Directory('${root.path}/probe');
      await probeDirectory.create();
      await File('${probeDirectory.path}/index.html').writeAsString(
        '<!doctype html><html><head><title>Cookie synchronization probe</title></head><body>Isolated WebView2 Cookie verification</body></html>',
      );
      await controller.addVirtualHostNameMapping(
        'account.bilibili.com',
        probeDirectory.path,
        WebviewHostResourceAccessKind.denyCors,
      );
      await controller.setUserAgent(ApiConstants.userAgent);
      await controller.loadUrl('https://account.bilibili.com/index.html');
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Webview(controller))),
      );
      await waitFor(() => completed || pageError != null);
      expect(pageError, isNull);
      expect(
        await controller.executeScript('location.hostname'),
        'account.bilibili.com',
      );
      expect(
        await controller.executeScript(
          'document.cookie.includes("bili_jct=isolated-csrf-test-only")',
        ),
        isTrue,
      );
      expect(
        await controller.executeScript('document.cookie.includes("SESSDATA=")'),
        isFalse,
      );
      await loading.cancel();
      await errors.cancel();
      await tester.pumpWidget(const SizedBox());
      await controller.dispose();
      var refreshes = 0;
      await tester.pumpWidget(
        RepaintBoundary(
          key: screenshotKey,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => VipCheckoutDialog(
                      cookies: cookies,
                      onRefresh: () async {
                        refreshes++;
                      },
                    ),
                  ),
                  child: const Text('打开官方页面'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开官方页面'));
      await waitFor(() => find.byType(Webview).evaluate().isNotEmpty);
      final official = tester.widget<Webview>(find.byType(Webview)).controller;
      final deadline = DateTime.now().add(const Duration(seconds: 45));
      while (!(await official.executeScript('document.title'))
          .toString()
          .contains('大会员')) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Official VIP page did not load');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        await official.executeScript('location.hostname'),
        'account.bilibili.com',
      );
      await capture('phase2-official-vip');
      await tester.tap(find.byTooltip('刷新会员状态'));
      await tester.pump();
      expect(refreshes, greaterThanOrEqualTo(1));
      await tester.tap(find.byTooltip('关闭收银台'));
      await tester.pumpAndSettle();
      expect(find.byType(Webview), findsNothing);
      await VipWebviewService.clearSession();
      final cleared = await VipWebviewService.channel.invokeListMethod<Map>(
        'cookieMetadata',
        {'profile': profile},
      );
      debugPrint(
        'Remaining isolated WebView Cookie names: ${cleared!.map((cookie) => cookie['name']).join(',')}',
      );
      expect(
        cleared.any(
          (cookie) => CookieService.sessionNames.contains(cookie['name']),
        ),
        isFalse,
      );
      debugPrint(
        'Official QR rendered; official VIP page loaded; HttpOnly + shared-profile Cookie sync and clear verified.',
      );
      await tester.pumpWidget(const SizedBox());
      client.close();
      expect(tester.takeException(), isNull);
      // WebView2 owns its test profile until the runner process exits.
    },
  );
}
