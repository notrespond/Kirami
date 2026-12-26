import 'dart:async';

import 'package:bilipure/app.dart';
import 'package:bilipure/core/download/download_store.dart';
import 'package:bilipure/core/history/history_store.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/storage/storage_service.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/update/app_version.dart';
import 'package:bilipure/core/update/update_service.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/ui/widgets/kirami_morph_tabs.dart';
import 'package:bilipure/ui/widgets/kirami_wordmark.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/download_task.dart';
import 'package:bilipure/models/global_search.dart';
import 'package:bilipure/models/history_entry.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/providers/changelog_provider.dart';
import 'package:bilipure/providers/download_provider.dart';
import 'package:bilipure/providers/history_provider.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/providers/update_provider.dart';
import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/providers/home_channel_providers.dart';
import 'package:bilipure/providers/player_providers.dart';
import 'package:bilipure/providers/search_providers.dart';
import 'package:bilipure/providers/storage_provider.dart';
import 'package:bilipure/ui/pages/profile/profile_page.dart';
import 'package:bilipure/ui/widgets/bili_nav_rail_item.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'support/fake_content_service.dart';
import 'support/fake_home_service.dart';
import 'support/fake_search_service.dart';

void expectCleanUi(WidgetTester tester) {
  final settingsVisible = find.text('外观').evaluate().isNotEmpty;
  final text = tester
      .widgetList<Text>(find.byType(Text))
      .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
      .join('\n');
  expect(
    text,
    isNot(
      matches(
        settingsVisible
            ? r'占位|示例|Phase|✨|WBI|ShaderService|Material You|万播放|万人在看|BV1Pure'
            : r'占位|示例|Phase|AI超分|✨|WBI|gpu-next|ShaderService|Material You|万播放|万人在看|BV1Pure',
      ),
    ),
  );
  if (!settingsVisible) expect(find.byType(Slider), findsNothing);
}

class _EmptyAnimeSources extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState();
}

class _EmptyAnimeProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

class _FakeAnimeCatalog implements AnimeMetadataProvider {
  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => [
    AnimeTimelineDay(
      weekday: DateTime.now().weekday,
      items: const [
        AnimeItem(
          key: 'pgc:1',
          title: '放送中的番剧',
          coverUrl: '',
          seasonId: 1,
          badge: '更新至第 3 话',
        ),
      ],
    ),
  ];

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async =>
      const AnimeIndexPage(items: [], page: 1, hasMore: false);

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) async =>
      const [];

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) async => const [];

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async => throw UnimplementedError();
}

void main() {
  Future<_MemorySettingsStore> mount(
    WidgetTester tester,
    Size size, {
    AppSettings? initialSettings,
    bool settingsExisted = false,
    AppVersionInfo? appVersion,
    UpdateService? updateService,
    List<UpdateRelease>? changelogReleases,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settingsStore = _MemorySettingsStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(),
          ),
          homeServiceProvider.overrideWith((ref) async => FakeHomeService()),
          liveServiceProvider.overrideWith((ref) async => _EmptyLiveService()),
          searchServiceProvider.overrideWith(
            (ref) async => FakeSearchService(),
          ),
          animeCatalogProvider.overrideWith((ref) async => _FakeAnimeCatalog()),
          animeSourcesProvider.overrideWith(_EmptyAnimeSources.new),
          animeProgressProvider.overrideWith(_EmptyAnimeProgress.new),
          settingsStoreProvider.overrideWithValue(settingsStore),
          if (initialSettings != null)
            initialSettingsProvider.overrideWithValue(initialSettings),
          settingsExistedAtStartupProvider.overrideWithValue(settingsExisted),
          storageServiceProvider.overrideWithValue(_TestStorageService()),
          historyStoreProvider.overrideWithValue(_MemoryHistoryStore()),
          downloadStoreProvider.overrideWithValue(_MemoryDownloadStore()),
          if (appVersion != null)
            appVersionProvider.overrideWithValue(appVersion),
          if (updateService != null)
            updateServiceProvider.overrideWithValue(updateService),
          if (changelogReleases != null)
            changelogProvider.overrideWith(
              () => _TestChangelogController(changelogReleases),
            ),
        ],
        child: const BiliPureApp(),
      ),
    );
    await tester.pumpAndSettle();
    return settingsStore;
  }

  testWidgets(
    'Material shell preserves navigation, theme and search shortcuts',
    (tester) async {
      await mount(tester, const Size(1120, 720));
      expect(find.byType(KiramiWordmark), findsOneWidget);
      expect(find.byKey(const Key('desktop-navigation')), findsOneWidget);
      final rootScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      final darkTheme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(rootScaffold.backgroundColor, darkTheme.scaffoldBackgroundColor);
      expect(
        tester
            .widget<ColoredBox>(
              find.byKey(const Key('floating-main-stage-canvas')),
            )
            .color,
        darkTheme.colorScheme.surfaceContainer.withValues(
          alpha: AppTheme.darkSurfaceGlowOpacity,
        ),
      );
      final theme = Theme.of(
        tester.element(find.byKey(const Key('desktop-navigation'))),
      );
      expect(
        theme.navigationRailTheme.unselectedLabelTextStyle?.fontWeight,
        FontWeight.w500,
      );
      expect(
        theme.navigationBarTheme.labelTextStyle?.resolve({
          WidgetState.selected,
        })?.fontWeight,
        FontWeight.w500,
      );
      expect(
        theme.navigationBarTheme.labelTextStyle?.resolve({})?.fontWeight,
        FontWeight.w500,
      );
      expect(find.text('城市夜景实录'), findsOneWidget);
      expect(find.byIcon(Icons.palette_outlined), findsNothing);
      expect(find.byTooltip('打开当前播放页'), findsNothing);
      expectCleanUi(tester);
      expect(
        tester.getSize(find.byKey(const Key('theme-toggle'))),
        const Size(34, 34),
      );
      expect(
        tester.getSize(find.byKey(const Key('top-downloads'))),
        const Size(34, 34),
      );
      expect(
        tester.getSize(find.byKey(const Key('top-watch-later'))).height,
        34,
      );
      final restSegment = tester.widget<AnimatedContainer>(
        find.byKey(const Key('theme-toggle')),
      );
      final restDecoration = restSegment.decoration! as BoxDecoration;
      final restRadius = restDecoration.borderRadius! as BorderRadius;
      final segmentCs = Theme.of(
        tester.element(find.byKey(const Key('theme-toggle'))),
      ).colorScheme;
      expect(restRadius.topLeft.x, 4);
      expect(restRadius.topRight.x, 17);
      expect(restDecoration.color, segmentCs.surfaceContainerHigh);
      final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await hover.addPointer(location: Offset.zero);
      addTearDown(hover.removePointer);
      await tester.pump();
      await hover.moveTo(
        tester.getCenter(find.byKey(const Key('theme-toggle'))),
      );
      await tester.pumpAndSettle();
      final hoveredSegment = tester.widget<AnimatedContainer>(
        find.byKey(const Key('theme-toggle')),
      );
      final hoveredDecoration = hoveredSegment.decoration! as BoxDecoration;
      final hoveredRadius = hoveredDecoration.borderRadius! as BorderRadius;
      expect(hoveredRadius.topLeft.x, 8);
      expect(hoveredRadius.topRight.x, 17);
      expect(
        hoveredDecoration.color,
        Color.alphaBlend(
          segmentCs.onSurface.withValues(alpha: 0.08),
          segmentCs.surfaceContainerHigh,
        ),
      );
      final segmentInk = tester.widget<InkWell>(
        find
            .descendant(
              of: find.byKey(const Key('theme-toggle')),
              matching: find.byType(InkWell),
            )
            .first,
      );
      expect(segmentInk.hoverColor, Colors.transparent);
      expect(segmentInk.highlightColor, Colors.transparent);
      expect(segmentInk.focusColor, Colors.transparent);
      await hover.moveTo(const Offset(1, 1));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('theme-toggle')));
      await tester.pumpAndSettle();
      final lightTheme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(lightTheme.brightness, Brightness.light);
      final lightScaffold = tester.widget<Scaffold>(
        find.byType(Scaffold).first,
      );
      expect(lightScaffold.backgroundColor, lightTheme.scaffoldBackgroundColor);
      expect(lightScaffold.backgroundColor, isNot(darkTheme.scaffoldBackgroundColor));
      await tester.tap(find.text('动态'));
      await tester.pump();
      // Primary pages now live in a single IndexedStack; switching should be
      // immediate and must not wait for a route transition.
      expect(find.text('登录后查看关注动态'), findsOneWidget);
      await tester.pumpAndSettle();
      final navItems = tester
          .widgetList<NavRailPillItem>(find.byType(NavRailPillItem))
          .toList();
      expect(navItems, hasLength(6));
      final selectedItem = navItems.singleWhere((item) => item.isSelected);
      expect(selectedItem.type, BiliNavType.dynamicFeed);
      await tester.tap(find.text('直播'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('暂无直播'), findsOneWidget);
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('外观'), findsOneWidget);
      expect(
        tester.widget<NavRailPillItem>(find.byType(NavRailPillItem).last).type,
        BiliNavType.settings,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('global-search-overlay')), findsOneWidget);
      expect(find.byKey(const Key('command-palette-input')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('global-search-overlay')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final searchFrameBefore = tester.getSize(
        find.byKey(const Key('search-frame')),
      );
      await tester.tap(find.byKey(const Key('global-search')));
      await tester.pumpAndSettle();
      final searchFrameAfter = tester.getSize(
        find.byKey(const Key('search-frame')),
      );
      expect(searchFrameAfter.width, greaterThan(searchFrameBefore.width + 20));
      final searchFrame = tester.widget<AnimatedContainer>(
        find.byKey(const Key('search-frame')),
      );
      final searchDecoration = searchFrame.decoration! as BoxDecoration;
      expect(searchDecoration.borderRadius, BorderRadius.circular(14));
      expect(
        searchDecoration.color,
        Theme.of(tester.element(find.byKey(const Key('search-frame'))))
            .colorScheme
            .surfaceContainerHigh,
      );
      expect(searchDecoration.border, isNotNull);
      expect(
        (searchDecoration.border! as Border).top.color.a,
        closeTo(0.42, 0.01),
      );
      expect(find.byTooltip('清空搜索'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const Key('global-search')),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.maxLines, 1);
      expect(field.style?.fontSize, 13);
      expect(field.style?.height, 1.2);
      expect(field.style?.leadingDistribution, TextLeadingDistribution.even);
      expect(field.strutStyle?.forceStrutHeight, isTrue);
      expect(field.textAlignVertical, TextAlignVertical.center);
      expect(field.decoration, isNull);
      expect(find.byKey(const Key('global-search-hint')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('global-search'))).width,
        greaterThan(100),
      );
      await tester.enterText(find.byKey(const Key('global-search')), '动画 & 音乐');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('综合'), findsOneWidget);
      expect(find.text('片源直搜'), findsWidgets);
      expect(find.text('搜索结果视频'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(KiramiMorphTabs<SearchTab>),
          matching: find.text('番剧'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(KiramiMorphTabs<SearchTab>),
          matching: find.text('直播'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(
        find.descendant(
          of: find.byType(KiramiMorphTabs<SearchTab>),
          matching: find.text('视频'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pump();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('global-search')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.byKey(const Key('navigation-account')));
      await tester.pumpAndSettle();
      expect(find.text('账号与大会员'), findsOneWidget);
      expect(find.byKey(const Key('login-button')), findsOneWidget);
      expectCleanUi(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('player route validates missing and malformed video links', (
    tester,
  ) async {
    await mount(tester, const Size(1120, 720));
    final router = GoRouter.of(
      tester.element(find.byKey(const Key('global-search'))),
    );
    router.go('/player');
    await tester.pumpAndSettle();
    expect(find.text('尚未选择视频'), findsOneWidget);
    router.go('/player?bvid=not-a-video');
    await tester.pumpAndSettle();
    expect(find.text('无法识别视频地址'), findsOneWidget);
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');
    expect(tester.takeException(), isNull);
  });

  testWidgets('router redirects /space/:mid and shows localized error page on unknown routes', (
    tester,
  ) async {
    await mount(tester, const Size(1120, 720));
    final router = GoRouter.of(
      tester.element(find.byKey(const Key('global-search'))),
    );
    router.go(
      '/space/42',
      extra: {'name': '测试UP', 'avatar': 'https://i0.hdslb.com/a.jpg'},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final redirected = router.routeInformationProvider.value.uri;
    expect(redirected.path, '/profile');
    expect(redirected.queryParameters['mid'], '42');
    expect(redirected.queryParameters['name'], '测试UP');
    expect(redirected.queryParameters['face'], 'https://i0.hdslb.com/a.jpg');
    expect(tester.widget<ProfilePage>(find.byType(ProfilePage)).mid, 42);
    expect(find.text('Page Not Found'), findsNothing);

    router.push('/space/43');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.widgetList<ProfilePage>(find.byType(ProfilePage)).last.mid,
      43,
    );
    expect(find.text('Page Not Found'), findsNothing);

    router.go('/no-such-route');
    await tester.pumpAndSettle();
    expect(find.text('页面不存在'), findsOneWidget);
    expect(find.text('返回首页'), findsOneWidget);
    expect(find.text('Page Not Found'), findsNothing);
    expect(find.text('Go to home page'), findsNothing);

    await tester.tap(find.text('返回首页'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');
    expect(tester.takeException(), isNull);
  });

  testWidgets('BV search input submits to the player route', (tester) async {
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<BiliPlaybackService>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(),
          ),
          homeServiceProvider.overrideWith((ref) async => FakeHomeService()),
          liveServiceProvider.overrideWith((ref) async => _EmptyLiveService()),
          playbackServiceProvider.overrideWith((ref) => pending.future),
        ],
        child: const BiliPureApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('global-search')),
      'https://www.bilibili.com/video/BV1GJ411x7h7',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final router = GoRouter.of(
      tester.element(find.byKey(const Key('global-search'))),
    );
    final uri = router.routeInformationProvider.value.uri;
    expect(uri.path, '/player');
    expect(uri.queryParameters['bvid'], 'BV1GJ411x7h7');
    expect(find.byType(PiliLoader), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home channels call independent endpoints', (tester) async {
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeHomeService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(),
          ),
          homeServiceProvider.overrideWith((ref) async => service),
          liveServiceProvider.overrideWith((ref) async => _EmptyLiveService()),
        ],
        child: const BiliPureApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.recommendCalls, 1);

    await tester.tap(find.byKey(const Key('home-channel-hot')));
    await tester.pumpAndSettle();
    expect(service.popularCalls, 1);

    await tester.tap(find.byKey(const Key('home-channel-game')));
    await tester.pumpAndSettle();
    expect(service.regionPopularCalls, contains(4));

    await tester.tap(find.byKey(const Key('region-sort-latest')));
    await tester.pumpAndSettle();
    expect(service.regionLatestCalls, contains(4));

    await tester.tap(find.byKey(const Key('home-channel-bangumi')));
    await tester.pumpAndSettle();
    expect(service.seasonCalls, contains('all'));

    await tester.tap(find.byKey(const Key('bangumi-filter-bangumi')));
    await tester.pumpAndSettle();
    expect(service.seasonCalls, contains('bangumi'));
    expect(tester.takeException(), isNull);
  });

  for (final width in [360.0, 600.0, 768.0, 1024.0]) {
    testWidgets('all pages fit width $width in both themes', (tester) async {
      await mount(tester, Size(width, 640));
      final context = tester.element(find.byKey(const Key('global-search')));
      final router = GoRouter.of(context);
      for (final light in [false, true]) {
        if (light) {
          await tester.tap(find.byKey(const Key('theme-toggle')));
          await tester.pumpAndSettle();
        }
        for (final path in [
          '/',
          '/dynamic',
          '/live',
          '/anime',
          '/history',
          '/watch-later',
          '/profile',
          '/settings',
          '/player',
          '/search?q=动画%20%26%20音乐',
          '/vip',
        ]) {
          router.go(path);
          if (path == '/live') {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 500));
          } else {
            await tester.pumpAndSettle();
          }
          expectCleanUi(tester);
          expect(
            find.byType(NavigationBar),
            width < 768 ? findsOneWidget : findsNothing,
          );
          if (width < 768) {
            final navigation = tester.widget<NavigationBar>(
              find.byType(NavigationBar),
            );
            expect(navigation.destinations, hasLength(7));
          }
          expect(tester.takeException(), isNull);
        }
      }
    });
  }

  testWidgets('resizing retains page and search input without overflow', (
    tester,
  ) async {
    await mount(tester, const Size(1120, 720));
    await tester.enterText(find.byKey(const Key('global-search')), '保留搜索词');
    for (final width in [1360.0, 980.0, 768.0, 767.0, 480.0, 360.0, 1120.0]) {
      tester.view.physicalSize = Size(width, 640);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('global-search')))
            .controller!
            .text,
        '保留搜索词',
      );
      expect(find.text('城市夜景实录'), findsOneWidget);
      expectCleanUi(tester);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('post-update highlights show once and persist lastSeen', (
    tester,
  ) async {
    const release = UpdateRelease(
      version: '0.1.2',
      date: '2026-12-01',
      notes: [],
      downloadUrl: '',
      sha256: '',
      buildNumber: 3,
      highlights: '本次更新亮点',
      sections: {
        'added': ['新增更新亮点'],
      },
    );
    final store = await mount(
      tester,
      const Size(1120, 720),
      initialSettings: const AppSettings(lastSeenAppVersion: '0.1.1'),
      appVersion: const AppVersionInfo(version: '0.1.2', buildNumber: 3),
      changelogReleases: const [release],
    );
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new-version-highlights')), findsOneWidget);
    expect(find.text('新增更新亮点'), findsOneWidget);
    await tester.tap(find.byKey(const Key('highlights-dismiss')));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(find.byKey(const Key('new-version-highlights')), findsNothing);
    expect(store.value.lastSeenAppVersion, '0.1.2');
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.byKey(const Key('new-version-highlights')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fresh install records version without highlights', (
    tester,
  ) async {
    const release = UpdateRelease(
      version: '0.1.2',
      date: '',
      notes: [],
      downloadUrl: '',
      sha256: '',
    );
    final store = await mount(
      tester,
      const Size(1120, 720),
      initialSettings: const AppSettings(),
      appVersion: const AppVersionInfo(version: '0.1.2', buildNumber: 3),
      changelogReleases: const [release],
    );
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new-version-highlights')), findsNothing);
    expect(store.value.lastSeenAppVersion, '0.1.2');
  });

  testWidgets(
    'legacy settings upgrade shows highlights for an unknown version',
    (tester) async {
      const release = UpdateRelease(
        version: '0.1.2',
        date: '',
        notes: [],
        downloadUrl: '',
        sha256: '',
        buildNumber: 3,
        highlights: '旧安装升级亮点',
      );
      final store = await mount(
        tester,
        const Size(1120, 720),
        initialSettings: const AppSettings(),
        settingsExisted: true,
        appVersion: const AppVersionInfo(version: '0.1.2', buildNumber: 3),
        changelogReleases: const [release],
      );
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-version-highlights')), findsOneWidget);
      expect(find.text('旧安装升级亮点'), findsOneWidget);
      await tester.tap(find.byKey(const Key('highlights-dismiss')));
      await tester.pumpAndSettle();
      await tester.pump();
      expect(store.value.lastSeenAppVersion, '0.1.2');
    },
  );

  testWidgets('silent non-mandatory update uses a toast, not a dialog', (
    tester,
  ) async {
    await mount(
      tester,
      const Size(1120, 720),
      initialSettings: const AppSettings(lastSeenAppVersion: '0.1.0'),
      appVersion: const AppVersionInfo(version: '0.1.0', buildNumber: 1),
      updateService: _TestUpdateService(mandatory: false),
    );
    await tester.pump(const Duration(seconds: 4, milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-dialog-card')), findsNothing);
    expect(find.byKey(const Key('update-toast')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('silent mandatory update opens the full dialog', (tester) async {
    await mount(
      tester,
      const Size(1120, 720),
      initialSettings: const AppSettings(lastSeenAppVersion: '0.1.0'),
      appVersion: const AppVersionInfo(version: '0.1.0', buildNumber: 1),
      updateService: _TestUpdateService(mandatory: true),
    );
    await tester.pump(const Duration(seconds: 4, milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-dialog-card')), findsOneWidget);
    expect(find.text('软件更新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _TestChangelogController extends ChangelogController {
  _TestChangelogController(this.releases);

  final List<UpdateRelease> releases;

  @override
  Future<List<UpdateRelease>> build() async => releases;
}

class _TestUpdateService implements UpdateService {
  _TestUpdateService({required this.mandatory});

  final bool mandatory;

  static const _sha =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  UpdateRelease get _release => UpdateRelease(
    version: '0.2.0',
    date: '2026-12-01',
    notes: const ['测试更新'],
    downloadUrl: 'https://example.com/Kirami-Setup-0.2.0-x64.exe',
    sha256: _sha,
    buildNumber: 2,
    mandatory: mandatory,
  );

  @override
  bool get configured => true;

  @override
  Future<UpdateCheckResult> check({
    required String channel,
    required String currentVersion,
    required int currentBuildNumber,
  }) async {
    final release = _release;
    return UpdateCheckResult(
      manifest: UpdateManifest(latest: release, releases: [release]),
      release: release,
      available: true,
    );
  }

  @override
  Future<String> download(
    UpdateRelease release, {
    required void Function(double progress) onProgress,
    void Function(int received, int total)? onBytes,
    void Function()? onVerifying,
    void Function(String source)? onSource,
    CancelToken? cancelToken,
    bool preferFallback = false,
  }) async {
    onProgress(1);
    return 'C:\\Temp\\Kirami-Setup-0.2.0-x64.exe';
  }

  @override
  Future<String?> cachedInstaller(UpdateRelease release) async => null;

  @override
  Future<void> cleanupStaleCache({required String currentVersion}) async {}

  @override
  Future<void> launch(String path) async {}
}

class _MemorySettingsStore extends SettingsStore {
  AppSettings _value = const AppSettings();

  AppSettings get value => _value;

  @override
  Future<AppSettings> load() async => _value;

  @override
  Future<void> save(AppSettings settings) async {
    _value = settings;
  }
}

class _TestStorageService extends StorageService {
  @override
  Future<StorageStats> stats() async =>
      const StorageStats(coverBytes: 0, tempBytes: 0);

  @override
  Future<void> clear() async {}
}

class _MemoryHistoryStore extends HistoryStore {
  HistoryLocalState _state = const HistoryLocalState();

  @override
  Future<List<HistoryEntry>> load() async => _state.items;

  @override
  Future<void> save(List<HistoryEntry> entries) async {
    _state = HistoryLocalState(items: List.unmodifiable(entries));
  }

  @override
  Future<HistoryLocalState> loadState() async => _state;

  @override
  Future<void> saveState(HistoryLocalState state) async {
    _state = state;
  }
}

class _MemoryDownloadStore extends DownloadStore {
  List<DownloadTask> _tasks = const [];

  @override
  Future<List<DownloadTask>> load() async => _tasks;

  @override
  Future<void> save(List<DownloadTask> tasks) async {
    _tasks = List.unmodifiable(tasks);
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

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}
