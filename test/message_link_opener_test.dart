import 'package:bilipure/core/webview/in_app_link_policy.dart';
import 'package:bilipure/ui/pages/messages/widgets/message_link_opener.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  test('resolveMessageLink routes Bilibili search pages to native search', () {
    final search = resolveMessageLink(
      'https://search.bilibili.com/all?keyword=%E7%89%B9%E6%9C%97%E6%99%AE'
      '&from_comid=327261806048&search_half_screen=0&half_screen_page_type=0'
      '&scroll_to_fullscreen=0',
    );
    expect(search, isNotNull);
    expect(search!.kind, MessageLinkTargetKind.route);
    expect(search.location, '/search?q=%E7%89%B9%E6%9C%97%E6%99%AE');

    final keywordless = resolveMessageLink('https://search.bilibili.com/all');
    expect(keywordless!.location, '/search');

    final searchWithQ = resolveMessageLink(
      'https://search.bilibili.com/video?q=hololive',
    );
    expect(searchWithQ!.location, '/search?q=hololive');
  });

  test('resolveMessageLink routes Bilibili pages to built-in WebView and native pages', () {
    final judgement = resolveMessageLink(
      'https://www.bilibili.com/judgement/index',
      title: '风纪委员会',
    );
    expect(judgement?.kind, MessageLinkTargetKind.route);
    final judgementUri = Uri.parse(judgement!.location!);
    expect(judgementUri.path, '/webview');
    expect(
      judgementUri.queryParameters['url'],
      'https://www.bilibili.com/judgement/index',
    );
    expect(judgementUri.queryParameters['title'], '风纪委员会');

    // HTTP Bilibili links are upgraded to HTTPS cleanly.
    final securityNotice = resolveMessageLink(
      'http://account.bilibili.com/account/record?from=notice',
      title: '登录操作通知',
    );
    expect(securityNotice?.kind, MessageLinkTargetKind.route);
    final secUri = Uri.parse(securityNotice!.location!);
    expect(secUri.path, '/webview');
    expect(
      secUri.queryParameters['url'],
      'https://account.bilibili.com/account/record?from=notice',
    );

    final vipNotice = resolveMessageLink('https://big.bilibili.com/pc/index');
    expect(Uri.parse(vipNotice!.location!).path, '/webview');

    final shortLink = resolveMessageLink('https://b23.tv/abc123');
    expect(Uri.parse(shortLink!.location!).path, '/webview');

    final video = resolveMessageLink(
      'https://www.bilibili.com/video/BV1GJ411x7h8?t=45',
    );
    expect(video?.location, '/player?bvid=BV1GJ411x7h8&t=45');

    final live = resolveMessageLink('https://live.bilibili.com/777');
    expect(live?.location, '/live/777');

    final profile = resolveMessageLink('https://space.bilibili.com/12345');
    expect(profile?.location, '/profile?mid=12345');

    final external = resolveMessageLink('https://example.com/help');
    expect(external?.kind, MessageLinkTargetKind.external);
    expect(external?.externalUri?.toString(), 'https://example.com/help');

    expect(resolveMessageLink('javascript:alert(1)'), isNull);
    expect(
      shouldSyncBiliCookiesForHost('account.bilibili.com'),
      isTrue,
    );
    expect(
      shouldSyncBiliCookiesForHost('example.com'),
      isFalse,
    );
  });

  testWidgets(
    'openMessageLink pushes native /search route for Bilibili search links',
    (tester) async {
      String? pushedKeyword;
      var webviewOpened = false;
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => openMessageLink(
                    context,
                    'https://search.bilibili.com/all?keyword=%E7%89%B9%E6%9C%97%E6%99%AE'
                    '&from_comid=327261806048&search_half_screen=0'
                    '&half_page_type=0&scroll_to_fullscreen=0',
                  ),
                  child: const Text('搜索关键词'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/search',
            builder: (_, state) {
              pushedKeyword = state.uri.queryParameters['q'];
              return Scaffold(body: Text('SEARCH:$pushedKeyword'));
            },
          ),
          GoRoute(
            path: '/webview',
            builder: (_, state) {
              webviewOpened = true;
              return const Scaffold(body: Text('INAPP'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.tap(find.text('搜索关键词'));
      await tester.pumpAndSettle();

      expect(pushedKeyword, '特朗普');
      expect(webviewOpened, isFalse);
      expect(find.text('SEARCH:特朗普'), findsOneWidget);
    },
  );

  testWidgets('openMessageLink pushes built-in /webview route via GoRouter', (
    tester,
  ) async {
    String? pushedUrl;
    String? pushedTitle;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => openMessageLink(
                  context,
                  'https://big.bilibili.com/pc/index',
                  title: '大会员服务开通成功通知',
                ),
                child: const Text('查看详情'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/webview',
          builder: (_, state) {
            pushedUrl = state.uri.queryParameters['url'];
            pushedTitle = state.uri.queryParameters['title'];
            return Scaffold(body: Text('INAPP:$pushedTitle'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();

    expect(pushedUrl, 'https://big.bilibili.com/pc/index');
    expect(pushedTitle, '大会员服务开通成功通知');
    expect(find.text('INAPP:大会员服务开通成功通知'), findsOneWidget);
  });
}
