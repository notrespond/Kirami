import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'official QR is visible, refreshable and survives native window resize',
    (tester) async {
      final desktop = DesktopWindow.initialize();
      final native = WindowManager.instance.getCurrent()!;
      // Memory-only anonymous sessions. Never open personal storage or checkout.
      final cookies = CookieService(CookieJar());
      final client = BiliDioClient(cookies: cookies);
      final key = GlobalKey();
      final container = ProviderContainer(
        overrides: [
          desktopWindowProvider.overrideWithValue(desktop),
          biliClientProvider.overrideWith((ref) async => client),
          accountProvider.overrideWith(_AnonymousAccount.new),
          authServiceProvider.overrideWith((ref) async => AuthService(client)),
          settingsStoreProvider.overrideWithValue(_MemorySettingsStore()),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(key: key, child: const BiliPureApp()),
        ),
      );
      desktop.show();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigation-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('login-button')));
      await tester.pump();

      Future<void> waitForQr() async {
        final deadline = DateTime.now().add(const Duration(seconds: 40));
        while (find.byType(QrImageView).evaluate().isEmpty) {
          if (DateTime.now().isAfter(deadline)) {
            throw StateError('The real anonymous QR did not render');
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pump();
        expect(tester.getSize(find.byType(QrImageView)), const Size(184, 184));
        expect(tester.takeException(), isNull);
      }

      Future<void> capture(String name) async {
        const directory = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
        if (directory.isEmpty) return;
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$directory/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      }

      await waitForQr();
      final originalQrKey = tester
          .widget<QrImageView>(find.byType(QrImageView))
          .key;
      await capture('qr-fixed-dark');
      for (final width in [980.0, 800.0, 768.0, 767.0, 600.0, 390.0, 360.0]) {
        native.setSize(Size(width, 720).toNative(), false);
        await tester.pump(const Duration(milliseconds: 15));
        expect(find.byType(QrImageView), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      // Timer-based commits require real time in an integration test.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(
        tester.widget<QrImageView>(find.byType(QrImageView)).key,
        originalQrKey,
      );
      await capture('qr-fixed-mobile-dark');
      await tester.tap(find.text('刷新二维码'));
      await tester.pump();
      await waitForQr();
      expect(
        tester.widget<QrImageView>(find.byType(QrImageView)).key,
        isNot(originalQrKey),
      );
      await tester.tap(find.byTooltip('关闭登录'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('theme-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('login-button')));
      await tester.pump();
      await waitForQr();
      await capture('qr-fixed-mobile-light');
      await tester.tap(find.byTooltip('关闭登录'));
      await tester.pumpAndSettle();
      expect(await cookies.sessionCookies(), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      client.close();
      debugPrint(
        'Real anonymous QR render + refresh + dark/light + native resizing verified; no account confirmed.',
      );
    },
  );
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _MemorySettingsStore extends SettingsStore {
  AppSettings _value = const AppSettings();

  @override
  Future<AppSettings> load() async => _value;

  @override
  Future<void> save(AppSettings settings) async {
    _value = settings;
  }
}
