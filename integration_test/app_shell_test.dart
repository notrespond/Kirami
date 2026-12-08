import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/router/app_router.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import 'package:bilipure/ui/widgets/kirami_wordmark.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'offline Material UI, account states, resizing and window controls',
    (tester) async {
      final desktop = DesktopWindow.initialize();
      final native = WindowManager.instance.getCurrent()!;
      final screenshotKey = GlobalKey();
      final container = ProviderContainer(
        overrides: [
          desktopWindowProvider.overrideWithValue(desktop),
          accountProvider.overrideWith(_AnonymousAccount.new),
          biliClientProvider.overrideWith(
            (ref) => throw StateError(
              'UI verification must not access personal cookies',
            ),
          ),
          authServiceProvider.overrideWith(
            (ref) =>
                throw StateError('UI verification must not access the network'),
          ),
          liveServiceProvider.overrideWith((ref) async => _EmptyLiveService()),
          settingsStoreProvider.overrideWithValue(_MemorySettingsStore()),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: screenshotKey,
            child: const BiliPureApp(),
          ),
        ),
      );
      desktop.show();
      await tester.pumpAndSettle();
      expect(find.byType(KiramiWordmark), findsOneWidget);
      expect(native.size.toSize().width, closeTo(1120, 2));

      void check() {
        final text = tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data ?? '')
            .join('\n');
        expect(
          text,
          isNot(matches(r'占位|示例|Phase|AI超分|✨|WBI|gpu-next|Material You')),
        );
        expect(tester.takeException(), isNull);
      }

      Future<void> capture(String name) async {
        const path = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
        if (path.isEmpty) return;
        await Directory(path).create(recursive: true);
        final boundary =
            screenshotKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$path/$name.png').writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      }

      final router = container.read(routerProvider);
      for (final light in [false, true]) {
        if (light) {
          await tester.tap(find.byKey(const Key('theme-toggle')));
          await tester.pumpAndSettle();
        }
        for (final page in [
          (path: '/', name: 'home'),
          (path: '/dynamic', name: 'dynamic'),
          (path: '/live', name: 'live'),
          (path: '/player', name: 'player'),
          (path: '/search?q=动画%20%26%20音乐', name: 'search'),
          (path: '/vip', name: 'account'),
        ]) {
          router.go(page.path);
          if (page.path == '/live') {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 500));
          } else {
            await tester.pumpAndSettle();
          }
          check();
          await capture('ui-${page.name}-${light ? 'light' : 'dark'}');
        }
        final context = tester.element(find.byKey(const Key('global-search')));
        PiliToast.show(context, '链接已复制', icon: Icons.check_rounded);
        await tester.pumpAndSettle();
        expect(find.text('链接已复制'), findsOneWidget);
        await capture('ui-toast-${light ? 'light' : 'dark'}');
        await tester.pump(const Duration(milliseconds: 2000));
        await tester.pumpAndSettle();
        expect(find.text('链接已复制'), findsNothing);
      }

      final account = Account(
        mid: 123,
        name: '测试账号',
        avatarUrl: '',
        vip: VipInfo(type: 2, status: 1, expiresAt: DateTime(2027, 8, 19)),
      );
      container.read(accountProvider.notifier).authenticated(account);
      await tester.pumpAndSettle();
      expect(find.text('年度大会员'), findsOneWidget);
      expect(find.byKey(const Key('vip-checkout-button')), findsOneWidget);
      check();
      await capture('ui-account-signed-in-light');

      for (final width in [980.0, 768.0, 767.0, 600.0, 390.0, 360.0]) {
        native.setSize(Size(width, 720).toNative(), false);
        await tester.pumpAndSettle();
        check();
      }
      await capture('ui-account-mobile-light');
      expect(find.byType(NavigationBar), findsOneWidget);
      for (final label in ['首页', '动态', '直播', '账号']) {
        await tester.tap(find.text(label).last);
        if (label == '直播') {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
        } else {
          await tester.pumpAndSettle();
        }
        check();
      }
      await tester.tap(find.byKey(const Key('theme-toggle')));
      await tester.pumpAndSettle();
      await capture('ui-account-mobile-dark');

      native.setSize(const Size(1120, 720).toNative(), false);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('global-search')), '动画 & 音乐');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('“动画 & 音乐”'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsOneWidget);
      desktop.toggleMaximize();
      await tester.pumpAndSettle();
      expect(native.isMaximized, isTrue);
      expect(find.byTooltip('向下还原'), findsOneWidget);
      desktop.toggleMaximize();
      await tester.pumpAndSettle();
      expect(native.isMaximized, isFalse);
      expect(find.byTooltip('最大化'), findsOneWidget);
      desktop.minimize();
      expect(native.isMinimized, isTrue);
      native.restore();
      desktop.show();
      await tester.pumpAndSettle();
      expect(native.isVisible, isTrue);
      check();
      await tester.pumpWidget(const SizedBox());
      container.dispose();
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

class _EmptyLiveService extends BiliLiveService {
  _EmptyLiveService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  @override
  Future<LiveRoomPage> rooms({int page = 1, int pageSize = 20}) async {
    return const LiveRoomPage(rooms: [], hasMore: false);
  }

  @override
  Future<List<LiveRoom>> followedRooms({int pageSize = 10}) async => const [];
}
