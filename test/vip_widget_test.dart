import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/ui/pages/vip/vip_page.dart';
import 'package:bilipure/ui/widgets/account_avatar.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'auth_test.dart' show AuthAdapter;

class FixtureAccount extends AccountController {
  FixtureAccount(this.fixture);
  final Account? fixture;
  @override
  Future<Account?> build() async => fixture;
}

void main() {
  testWidgets(
    'avatar requests the Bilibili image with Referer and bounded decode',
    (tester) async {
      const account = Account(
        mid: 1,
        name: '测试',
        avatarUrl: 'https://i0.hdslb.com/bfs/face/example.jpg',
        vip: VipInfo(type: 0, status: 0),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AccountAvatar(account: account, size: 48)),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image));
      final resized = image.image as ResizeImage;
      final network = resized.imageProvider as CachedNetworkImageProvider;
      expect(
        network.url,
        'https://i0.hdslb.com/bfs/face/example.jpg@160w_160h_1c.webp',
      );
      expect(network.headers?['Referer'], 'https://www.bilibili.com/');
      expect(network.headers?['User-Agent'], contains('Chrome/126.0.0.0'));
      // 解码尺寸在绘制阶段按 DPR 计算（48 * 3.0 = 144），不再让缓存层在磁盘上重编码。
      expect(resized.width, 144);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final width in [390.0, 1120.0]) {
    for (final loggedIn in [false, true]) {
      testWidgets('VIP page real state at width $width loggedIn=$loggedIn', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final adapter = AuthAdapter();
        final client = BiliDioClient(
          cookies: CookieService(CookieJar()),
          adapter: adapter,
        );
        addTearDown(client.close);
        const account = Account(
          mid: 123,
          name: '测试账号',
          avatarUrl: '',
          vip: VipInfo(type: 2, status: 1),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountProvider.overrideWith(
                () => FixtureAccount(loggedIn ? account : null),
              ),
              authServiceProvider.overrideWith(
                (ref) async =>
                    AuthService(client, adapterFactory: () => adapter),
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: VipPage())),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('极简画质党_User'), findsNothing);
        if (loggedIn) {
          expect(find.text('测试账号'), findsOneWidget);
          expect(find.text('年度大会员'), findsOneWidget);
          expect(find.text('续费大会员'), findsOneWidget);
          expect(find.text('切换账号'), findsOneWidget);
        } else {
          expect(find.text('未登录'), findsOneWidget);
          await tester.tap(find.byKey(const Key('login-button')));
          await tester.pumpAndSettle();
          expect(find.byType(QrImageView), findsOneWidget);
          expect(find.text('等待扫码 · 二维码约 3 分钟内有效'), findsOneWidget);
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
          final polls = adapter.polls;
          expect(polls, 1);
          await tester.tap(find.byTooltip('关闭登录'));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 5));
          expect(adapter.polls, polls);
          expect(find.byType(QrImageView), findsNothing);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
