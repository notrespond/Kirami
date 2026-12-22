import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:bilipure/core/asr/asr_error_messages.dart';
import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/local_asr_plugin_manager.dart';
import 'package:bilipure/core/security/dpapi_secret_store.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/update/app_version.dart';
import 'package:bilipure/features/settings/widgets/pili_about_hero.dart';
import 'package:bilipure/core/storage/storage_service.dart';
import 'package:bilipure/core/update/update_service.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/local_asr_provider.dart';
import 'package:bilipure/providers/storage_provider.dart';
import 'package:bilipure/providers/update_provider.dart';
import 'package:bilipure/ui/pages/settings/settings_page.dart';
import 'package:bilipure/ui/widgets/bili_switch.dart';
import 'package:bilipure/ui/widgets/pili_settings_button.dart';
import 'package:bilipure/ui/widgets/pili_switch.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_asr_test_helpers.dart';

class _FakeStorage extends StorageService {
  int clears = 0;
  int cover = 1572864;
  int webview = 20480;
  int shader = 512;
  int temp = 1048576;
  Set<StorageCacheCategory> lastCleared = const {};

  @override
  Future<StorageStats> stats() async => StorageStats(
    coverBytes: cover,
    webviewBytes: webview,
    shaderBytes: shader,
    tempBytes: temp,
  );

  @override
  Future<StorageClearResult> clearCategories(
    Set<StorageCacheCategory> categories,
  ) async {
    clears++;
    lastCleared = Set<StorageCacheCategory>.from(categories);
    var cleared = 0;
    if (categories.contains(StorageCacheCategory.covers)) {
      cleared += cover;
      cover = 0;
    }
    if (categories.contains(StorageCacheCategory.webview)) {
      cleared += webview;
      webview = 0;
    }
    if (categories.contains(StorageCacheCategory.shaders)) {
      cleared += shader;
      shader = 0;
    }
    if (categories.contains(StorageCacheCategory.temp)) {
      cleared += temp;
      temp = 0;
    }
    return StorageClearResult(clearedBytes: cleared, categories: categories);
  }
}

class _FakeUpdateService implements UpdateService {
  @override
  bool get configured => true;

  @override
  Future<UpdateCheckResult> check({
    required String channel,
    required String currentVersion,
    required int currentBuildNumber,
  }) async {
    const release = UpdateRelease(
      version: '0.2.0',
      date: '2026-11-22',
      notes: ['测试更新'],
      downloadUrl: 'https://example.com/bilipure.zip',
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      channel: 'stable',
    );
    return const UpdateCheckResult(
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
    return '';
  }

  @override
  Future<String?> cachedInstaller(UpdateRelease release) async => null;

  @override
  Future<void> cleanupStaleCache({required String currentVersion}) async {}

  @override
  Future<void> launch(String path) async {}
}

void main() {
  late Directory directory;
  late _FakeStorage storage;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bilipure-settings-ui-');
    storage = _FakeStorage();
  });
  tearDown(() => directory.delete(recursive: true));

  ProviderContainer containerFor({
    AppSettings initial = const AppSettings(),
    SettingsStore? store,
    LocalAsrPluginManager? localAsrManager,
    SecretStore? secretStore,
  }) {
    store ??= SettingsStore(directory: directory);
    final container = ProviderContainer(
      overrides: [
        translatorSecretStoreProvider.overrideWithValue(
          secretStore ?? _MemorySecretStore(),
        ),
        localAsrPluginManagerProvider.overrideWith((ref) {
          if (localAsrManager != null) return localAsrManager;
          final manager = LocalAsrPluginManager(
            pluginDirProvider: () async =>
                Directory('${directory.path}/plugins/asr'),
          );
          unawaited(manager.initialize());
          return manager;
        }),
        settingsStoreProvider.overrideWithValue(store),
        initialSettingsProvider.overrideWithValue(initial),
        storageServiceProvider.overrideWithValue(storage),
        updateServiceProvider.overrideWithValue(_FakeUpdateService()),
        appVersionProvider.overrideWithValue(
          const AppVersionInfo(version: '0.1.0', buildNumber: 1),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> pumpPage(
    WidgetTester tester,
    ProviderContainer container, {
    Size size = const Size(1120, 720),
    Brightness brightness = Brightness.dark,
    String initialTab = '',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(body: SettingsPage(initialTab: initialTab)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectOneScreen(WidgetTester tester) {
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scrollable.position.maxScrollExtent, lessThanOrEqualTo(1));
  }

  testWidgets('tabs and appearance keep all real settings', (tester) async {
    final container = containerFor();
    await pumpPage(tester, container);

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    expect(find.text('看番'), findsOneWidget);
    expect(find.text('高级'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('恢复默认'), findsOneWidget);

    expect(find.text('深浅色模式'), findsOneWidget);
    expect(find.text('主题色'), findsOneWidget);
    expect(find.text('跟随视频封面取色'), findsOneWidget);
    expect(find.text('二次元氛围背景'), findsNothing);
    expect(find.byType(BiliSwitch), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(PiliSwitch), findsWidgets);
    expect(find.byKey(const Key('settings-tabs')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('settings-follow-cover'))),
      const Size(36, 20),
    );
    expect(tester.getSize(find.byKey(const Key('settings-reset'))).height, 30);

    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).themeMode, ThemeMode.light);

    await tester.tap(find.byTooltip('森系绿'));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).palette, AppPalette.forest);

    await tester.tap(find.byKey(const Key('settings-follow-cover')));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).followCoverColor, isTrue);

    expectOneScreen(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback restores shader controls and collapses tier when off', (
    tester,
  ) async {
    final container = containerFor(
      initial: const AppSettings(lastVideoQualityQn: 116),
    );
    await pumpPage(tester, container);

    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(find.text('画面增强'), findsOneWidget);
    expect(find.text('画质增强模式'), findsOneWidget);
    expect(find.text('增强档位'), findsOneWidget);
    expect(find.text('清晰度记忆'), findsNothing);
    expect(find.text('已记忆'), findsNothing);
    expect(find.byKey(const Key('settings-quality-memory')), findsNothing);
    expect(find.byKey(const Key('settings-shader-tier')), findsOneWidget);
    expect(find.text('4K 120帧'), findsNothing);
    expect(find.text('1080P 60帧'), findsNothing);

    final shaderMenu = find.byKey(const Key('settings-shader-profile'));
    final shaderChevron = find.descendant(
      of: shaderMenu,
      matching: find.byType(AnimatedRotation),
    );
    expect(tester.widget<AnimatedRotation>(shaderChevron).turns, 0.0);
    await tester.tap(shaderMenu);
    await tester.pump();
    expect(tester.widget<AnimatedRotation>(shaderChevron).turns, 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shader-profile-off')));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(shaderChevron).turns, 0.0);
    expect(
      container.read(appSettingsProvider).shaderProfile,
      UpscaleProfile.off,
    );
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const Key('settings-shader-tier')), findsNothing);
    expect(find.text('增强档位'), findsNothing);

    await tester.tap(find.byKey(const Key('settings-shader-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shader-profile-anime4k')));
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).shaderProfile,
      UpscaleProfile.anime4k,
    );
    expect(find.byKey(const Key('settings-shader-tier')), findsOneWidget);

    await tester.tap(find.text('极致'));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).shaderTier, ShaderTier.ultra);

    expectOneScreen(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback live timeshift tier selector updates estimate and persists', (
    tester,
  ) async {
    final memoryStore = _MemorySettingsStore();
    final container = containerFor(store: memoryStore);
    await pumpPage(tester, container);
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();

    expect(find.text('直播'), findsOneWidget);
    expect(find.text('时移缓存'), findsOneWidget);
    final control = find.byKey(const Key('settings-live-timeshift-tier'));
    expect(control, findsOneWidget);
    expect(
      find.text('支持暂停与回看 · 约 2 分钟'),
      findsOneWidget,
    );
    expect(find.textContaining('退出即释放'), findsNothing);
    for (final label in ['关闭', '64 MB', '128 MB', '256 MB', '512 MB']) {
      expect(
        find.descendant(of: control, matching: find.text(label)),
        findsOneWidget,
      );
    }

    await tester.tap(
      find.descendant(of: control, matching: find.text('256 MB')),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).liveTimeshiftCacheTier,
      LiveTimeshiftCacheTier.mb256,
    );
    expect(find.textContaining('约 4 分钟'), findsOneWidget);
    expect(
      (await memoryStore.load()).liveTimeshiftCacheTier,
      LiveTimeshiftCacheTier.mb256,
    );

    await tester.tap(
      find.descendant(of: control, matching: find.text('关闭')),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).liveTimeshiftCacheTier,
      LiveTimeshiftCacheTier.off,
    );
    expect(find.text('支持暂停与回看'), findsOneWidget);
    expect(find.textContaining('分钟'), findsNothing);
    final labelStyles = tester.widgetList<AnimatedDefaultTextStyle>(
      find.ancestor(
        of: find.descendant(of: control, matching: find.text('512 MB')),
        matching: find.byType(AnimatedDefaultTextStyle),
      ),
    );
    expect(
      labelStyles.any(
        (widget) => widget.style.fontFeatures?.contains(
              const FontFeature.tabularFigures(),
            ) ??
            false,
      ),
      isTrue,
    );
    expectOneScreen(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('anime tab keeps sniff, Bangumi and proxy', (tester) async {
    final container = containerFor();
    await pumpPage(tester, container);

    await tester.tap(find.text('看番'));
    await tester.pumpAndSettle();
    expect(find.text('番剧与元数据'), findsOneWidget);
    expect(find.text('动态嗅探（实验）'), findsOneWidget);
    expect(find.text('使用 Bangumi 元数据'), findsOneWidget);
    expect(find.text('放送表与番剧索引使用 Bangumi'), findsNothing);

    final badge = find.byKey(const Key('settings-row-badge'));
    expect(badge, findsOneWidget);
    expect(
      find.descendant(of: badge, matching: find.text('建议开启')),
      findsOneWidget,
    );
    final badgeText = tester.widget<Text>(
      find.descendant(of: badge, matching: find.text('建议开启')),
    );
    expect(badgeText.maxLines, 1);
    expect(badgeText.overflow, TextOverflow.ellipsis);
    expect(badgeText.style?.fontWeight, FontWeight.w500);
    expect(
      badgeText.style?.fontWeight!.value ?? 0,
      lessThanOrEqualTo(FontWeight.w600.value),
    );
    expect(tester.getSize(badge).height, 18);
    final badgeBox = tester.widget<Container>(badge);
    final badgeDecoration = badgeBox.decoration! as BoxDecoration;
    expect(badgeDecoration.borderRadius, BorderRadius.circular(9));
    final titleRect = tester.getRect(find.text('使用 Bangumi 元数据'));
    final badgeRect = tester.getRect(badge);
    expect(badgeRect.left - titleRect.right, closeTo(6, 0.5));
    expect((badgeRect.center.dy - titleRect.center.dy).abs(), lessThan(0.5));
    expect(
      find.descendant(of: badge, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.descendant(of: badge, matching: find.byType(ScaleTransition)),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('anime-webview-sniff-toggle')));
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).animeWebViewSniffEnabled,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('settings-anime-bangumi')));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).animeBangumiEnabled, isTrue);

    final proxy = find.byKey(const Key('anime-bangumi-proxy'));
    await tester.enterText(proxy, 'PROXY 127.0.0.1:7890');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).animeBangumiProxy,
      'PROXY 127.0.0.1:7890',
    );

    expectOneScreen(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced tab keeps hardware, comment tools and cache only', (
    tester,
  ) async {
    final container = containerFor();
    await pumpPage(tester, container);

    await tester.tap(find.text('高级'));
    await tester.pumpAndSettle();
    expect(find.text('播放与硬件'), findsOneWidget);
    expect(find.text('评论与交互'), findsOneWidget);
    expect(find.text('存储'), findsOneWidget);
    expect(find.text('更新通道'), findsNothing);
    expect(find.text('运行信息'), findsNothing);
    expect(find.textContaining('libmpv'), findsNothing);
    expect(find.byKey(const Key('settings-check-update')), findsNothing);

    await tester.tap(find.byKey(const Key('settings-hardware-decoding')));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).hardwareDecoding, isFalse);

    expect(find.byKey(const Key('settings-rtx-vsr')), findsNothing);
    expect(find.textContaining('RTX VSR'), findsNothing);
    expect(container.read(appSettingsProvider).rtxVsr, isFalse);

    expect(find.text('1.5 MB'), findsOneWidget);
    expect(find.text('20.0 KB'), findsOneWidget);
    expect(find.text('512 B'), findsOneWidget);
    expect(find.text('1.0 MB'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-cache-cat-webview')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('settings-clear-cache')));
    await tester.pumpAndSettle();
    expect(storage.clears, 1);
    expect(storage.lastCleared, {
      StorageCacheCategory.covers,
      StorageCacheCategory.shaders,
      StorageCacheCategory.temp,
    });
    expect(storage.cover, 0);
    expect(storage.webview, 20480);
    expect(storage.shader, 0);
    expect(storage.temp, 0);
    expect(find.text('总占用 20.0 KB · 已选 0 B'), findsOneWidget);

    final advancedScroll = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(advancedScroll.position.maxScrollExtent, lessThan(80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('about tab shows hero and moved update controls', (tester) async {
    PiliAboutHero.resetIntroForTests();
    final container = containerFor();
    await pumpPage(tester, container);

    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pili-about-hero')), findsOneWidget);
    expect(find.byKey(const Key('kirami-handwriting')), findsOneWidget);
    expect(find.text('v0.1.0'), findsOneWidget);
    expect(find.text('纯净、轻量的桌面端二次元影音客户端'), findsOneWidget);
    expect(find.textContaining('Flutter · libmpv · Anime4K'), findsOneWidget);
    expect(find.byKey(const Key('settings-licenses')), findsOneWidget);
    expect(find.text('更新通道'), findsOneWidget);
    expect(find.textContaining('尚未检查'), findsOneWidget);

    await tester.tap(find.text('预览版'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).updateChannel,
      UpdateChannel.preview,
    );
    expect(find.textContaining('发现新版本 v0.2.0'), findsOneWidget);

    await tester.tap(find.byKey(const Key('auto-check-updates-toggle')));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).autoCheckUpdates, isFalse);

    await tester.tap(find.byKey(const Key('settings-check-update')));
    await tester.pumpAndSettle();
    expect(find.textContaining('发现新版本 v0.2.0'), findsOneWidget);
    expect(find.text('立即更新 v0.2.0'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('settings-check-update'))).height,
      30,
    );
    expect(find.byType(BackdropFilter), findsNothing);

    expectOneScreen(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('about tab opens from the route query', (tester) async {
    PiliAboutHero.resetIntroForTests();
    final container = containerFor();
    await pumpPage(tester, container, initialTab: 'about');
    expect(find.byKey(const Key('pili-about-hero')), findsOneWidget);
    expect(find.text('更新通道'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reset asks for confirmation and restores defaults', (
    tester,
  ) async {
    final container = containerFor(
      initial: const AppSettings(palette: AppPalette.forest),
    );
    await pumpPage(tester, container);

    await tester.tap(find.byKey(const Key('settings-reset')));
    await tester.pumpAndSettle();
    expect(find.text('恢复默认设置？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-reset-cancel')));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).palette, AppPalette.forest);

    await tester.tap(find.byKey(const Key('settings-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-reset-confirm')));
    await tester.pumpAndSettle();
    final reset = container.read(appSettingsProvider);
    expect(reset.palette, AppPalette.deepSea);
    expect(reset.themeMode, ThemeMode.dark);
    expect(reset.lastVideoQualityQn, isNull);
    expect(reset.lastLiveQualityQn, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings page renders in light theme', (tester) async {
    final container = containerFor();
    await pumpPage(tester, container, brightness: Brightness.light);
    expect(find.text('外观'), findsOneWidget);
    expect(find.byType(PiliSwitch), findsWidgets);
    await tester.tap(find.text('看番'));
    await tester.pumpAndSettle();
    expect(find.text('使用 Bangumi 元数据'), findsOneWidget);
    expect(find.text('建议开启'), findsOneWidget);
    final badge = find.byKey(const Key('settings-row-badge'));
    expect(badge, findsOneWidget);
    expect(
      find.descendant(of: badge, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.descendant(of: badge, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings tabs fit the narrowest 360px window without overflow', (
    tester,
  ) async {
    final container = containerFor();
    // 360px window minus shell padding and the desktop scrollbar leaves about
    // 326px for the settings page itself.
    await pumpPage(tester, container, size: const Size(326, 640));

    for (final label in ['播放', '看番', '快捷键', '高级', '关于', '外观']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'tab $label overflowed');
    }
    expect(find.text('外观'), findsOneWidget);
  });

  testWidgets(
    'desktop setting rows give all spare width to labels and keep controls intrinsic',
    (tester) async {
      final container = containerFor();
      await pumpPage(
        tester,
        container,
        size: const Size(1280, 800),
        initialTab: 'playback',
      );

      const gap = 20.0;
      const rowWidth =
          746.0; // 780px column - 16px*2 padding - 1px*2 card border

      Finder rowFinderFor(String title) =>
          find.ancestor(
            of: find.text(title),
            matching: find.byKey(const Key('settings-row')),
          );
      Finder labelFinderFor(Finder row) => find.descendant(
        of: row,
        matching: find.byKey(const Key('settings-row-label')),
      );
      Finder controlFinderFor(Finder row) => find.descendant(
        of: row,
        matching: find.byKey(const Key('settings-row-control')),
      );

      void expectDesktopRow(String title) {
        final row = rowFinderFor(title);
        expect(row, findsOneWidget, reason: title);
        final rowRect = tester.getRect(row);
        final labelRect = tester.getRect(labelFinderFor(row));
        final controlRect = tester.getRect(controlFinderFor(row));
        expect(rowRect.width, closeTo(rowWidth, 0.5), reason: title);
        expect(
          controlRect.left - labelRect.right,
          closeTo(gap, 0.5),
          reason: '$title uses one fixed breathing gap',
        );
        expect(
          labelRect.width,
          closeTo(rowRect.width - gap - controlRect.width, 0.5),
          reason: '$title label must fill everything left of its control',
        );
        expect(
          controlRect.right,
          closeTo(rowRect.right, 0.5),
          reason: '$title control keeps its intrinsic width at the right edge',
        );
      }

      // Playback tab: switch, dropdown and segmented rows share the rule.
      expectDesktopRow('画质增强模式');
      expectDesktopRow('增强档位');
      expectDesktopRow('自动音量均衡');
      expectDesktopRow('时移缓存');
      expect(
        tester.getSize(find.byKey(const Key('settings-audio-norm'))),
        const Size(36, 20),
      );
      final audioRow = rowFinderFor('自动音量均衡');
      final audioLabel = labelFinderFor(audioRow);
      final audioControl = controlFinderFor(audioRow);
      expect(
        tester.getSize(audioLabel).width,
        closeTo(rowWidth - gap - 36, 0.5),
      );
      expect(
        find.text(
          '基于 B 站响度元数据（EBU R128）动态平衡不同视频音量，不改变音量滑块位置',
        ),
        findsNothing,
      );
      expect(
        tester.getRect(audioLabel).height,
        closeTo(tester.getRect(find.text('自动音量均衡')).height, 0.5),
        reason: 'subtitle-free row must not leave trailing label spacing',
      );
      expect(
        tester.getRect(audioLabel).center.dy,
        closeTo(tester.getRect(audioControl).center.dy, 0.5),
        reason: 'subtitle-free title and switch must be vertically centered',
      );
      expect(
        tester.getRect(audioLabel).center.dy,
        closeTo(tester.getRect(audioRow).center.dy, 0.5),
      );
      final timeshiftRow = rowFinderFor('时移缓存');
      final timeshiftControl = controlFinderFor(timeshiftRow);
      expect(tester.getSize(timeshiftControl).height, inInclusiveRange(28, 32));
      expect(
        tester.getSize(labelFinderFor(timeshiftRow)).width,
        greaterThan(200),
        reason: 'timeshift subtitle must use the space up to the capsule',
      );

      // Advanced tab: comment link switch and storage button row.
      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();
      expectDesktopRow('硬件加速解码');
      expectDesktopRow('评论与简介网盘链接识别');
      expectDesktopRow('本地缓存');
      expect(
        tester.getSize(find.byKey(const Key('settings-comment-cloud-link'))),
        const Size(36, 20),
      );
      expect(
        find.text('自动识别评论和视频简介中的网盘分享链接及提取码，支持一键复制与打开'),
        findsNothing,
      );
      expect(find.text('降低 CPU 占用，建议保持开启'), findsNothing);

      // Appearance / anime / about tabs share the same row primitive.
      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      expectDesktopRow('深浅色模式');
      expectDesktopRow('主题色');
      expectDesktopRow('跟随视频封面取色');
      await tester.tap(find.text('看番'));
      await tester.pumpAndSettle();
      expectDesktopRow('动态嗅探（实验）');
      expectDesktopRow('使用 Bangumi 元数据');
      expect(find.text('放送表与番剧索引使用 Bangumi'), findsNothing);
      expect(find.text('建议开启'), findsOneWidget);
      expectDesktopRow('Bangumi 代理');
      await tester.tap(find.text('关于'));
      await tester.pumpAndSettle();
      expectDesktopRow('更新');
      expectDesktopRow('更新通道');
      expectDesktopRow('启动时自动检查更新');
      expect(find.text('仅 HTTPS 更新源生效'), findsNothing);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'setting rows stack cleanly and keep controls intact at minimum window width',
    (tester) async {
      final container = containerFor();
      // 360px minimum window minus shell padding and scrollbar leaves ~326px.
      await pumpPage(tester, container, size: const Size(326, 640));

      Finder rowFinderForTitle(String title) => find.ancestor(
        of: find.text(title),
        matching: find.byKey(const Key('settings-row')),
      );
      Finder controlFinderForRow(Finder row) => find.descendant(
        of: row,
        matching: find.byKey(const Key('settings-row-control')),
      );

      void expectStackedRowsOnCurrentTab(String tab) {
        final rows = find.byKey(const Key('settings-row'));
        for (var i = 0; i < rows.evaluate().length; i++) {
          final row = rows.at(i);
          final label = find.descendant(
            of: row,
            matching: find.byKey(const Key('settings-row-label')),
          );
          final control = find.descendant(
            of: row,
            matching: find.byKey(const Key('settings-row-control')),
          );
          final rowRect = tester.getRect(row);
          final labelRect = tester.getRect(label);
          final controlRect = tester.getRect(control);
          expect(
            labelRect.bottom,
            lessThanOrEqualTo(controlRect.top),
            reason: '$tab row $i must stack vertically',
          );
          expect(
            controlRect.left,
            closeTo(rowRect.left, 0.5),
            reason: '$tab row $i control starts at row left',
          );
          expect(
            controlRect.width,
            lessThanOrEqualTo(rowRect.width + 0.5),
            reason: '$tab row $i control must not overflow horizontally',
          );
          expect(
            labelRect.width,
            lessThanOrEqualTo(rowRect.width + 0.5),
            reason: '$tab row $i label must not overflow horizontally',
          );
        }
        expect(tester.takeException(), isNull, reason: 'tab $tab overflowed');
      }

      expectStackedRowsOnCurrentTab('外观');
      for (final label in ['播放', '看番', '快捷键', '高级', '关于', '外观']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expectStackedRowsOnCurrentTab(label);
      }

      await tester.ensureVisible(find.text('播放'));
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const Key('settings-audio-norm'))),
        const Size(36, 20),
      );
      final timeshiftRow = rowFinderForTitle('时移缓存');
      final timeshiftControl = controlFinderForRow(timeshiftRow);
      final rowRect = tester.getRect(timeshiftRow);
      final controlRect = tester.getRect(timeshiftControl);
      expect(tester.getSize(timeshiftControl).height, inInclusiveRange(28, 32));
      expect(controlRect.width, lessThanOrEqualTo(rowRect.width + 0.5));
      for (final label in ['关闭', '64 MB', '128 MB', '256 MB', '512 MB']) {
        expect(
          find.descendant(of: timeshiftControl, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(
        tester
            .getSize(find.text('支持暂停与回看 · 约 2 分钟'))
            .height,
        lessThan(24),
        reason: 'shortened subtitle stays on one natural line in narrow layout',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'redundant subtitles are removed and subtitle-free rows stay centered',
    (tester) async {
      final container = containerFor();
      await pumpPage(tester, container);

      Finder rowFor(String title) => find.ancestor(
        of: find.text(title),
        matching: find.byKey(const Key('settings-row')),
      );
      Finder labelFor(Finder row) => find.descendant(
        of: row,
        matching: find.byKey(const Key('settings-row-label')),
      );
      Finder controlFor(Finder row) => find.descendant(
        of: row,
        matching: find.byKey(const Key('settings-row-control')),
      );

      void expectCenteredRow(String title, {double? maxLabelHeight}) {
        final row = rowFor(title);
        expect(row, findsOneWidget, reason: title);
        final labelRect = tester.getRect(labelFor(row));
        final controlRect = tester.getRect(controlFor(row));
        final rowRect = tester.getRect(row);
        expect(
          labelRect.center.dy,
          closeTo(controlRect.center.dy, 0.5),
          reason: '$title label and control must be vertically centered',
        );
        expect(
          labelRect.center.dy,
          closeTo(rowRect.center.dy, 0.5),
          reason: '$title label must sit on the row center line',
        );
        final titleHeight = tester.getRect(find.text(title)).height;
        expect(
          labelRect.height,
          lessThanOrEqualTo(maxLabelHeight ?? titleHeight + 0.5),
          reason: '$title must not retain subtitle spacer height',
        );
      }

      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          '基于 B 站响度元数据（EBU R128）动态平衡不同视频音量，不改变音量滑块位置',
        ),
        findsNothing,
      );
      expect(find.text('仅作为播放器内手动开启时的默认偏好，不会自动开启'), findsNothing);
      expectCenteredRow('画质增强模式');
      expectCenteredRow('自动音量均衡');

      await tester.tap(find.text('看番'));
      await tester.pumpAndSettle();
      expect(find.text('放送表与番剧索引使用 Bangumi'), findsNothing);
      expect(find.text('建议开启'), findsOneWidget);
      expectCenteredRow('使用 Bangumi 元数据', maxLabelHeight: 18.5);

      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();
      expect(find.text('降低 CPU 占用，建议保持开启'), findsNothing);
      expect(
        find.text('自动识别评论和视频简介中的网盘分享链接及提取码，支持一键复制与打开'),
        findsNothing,
      );
      expectCenteredRow('硬件加速解码');
      expectCenteredRow('评论与简介网盘链接识别');

      await tester.tap(find.text('关于'));
      await tester.pumpAndSettle();
      expect(find.text('仅 HTTPS 更新源生效'), findsNothing);
      expectCenteredRow('启动时自动检查更新');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tab indicator slides between tabs', (tester) async {
    final container = containerFor();
    await pumpPage(tester, container);

    final indicator = find.byKey(const Key('settings-tab-indicator'));
    expect(indicator, findsOneWidget);
    final before = tester.getTopLeft(indicator).dx;

    await tester.tap(find.text('播放'));
    await tester.pump();
    await tester.pump();
    final start = tester.getTopLeft(indicator).dx;
    await tester.pump(const Duration(milliseconds: 100));
    final mid = tester.getTopLeft(indicator).dx;
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(indicator).dx;

    expect(after, isNot(before));
    expect(
      mid,
      inInclusiveRange(math.min(start, after), math.max(start, after)),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced tab toggles comment cloud link recognition and saves', (
    tester,
  ) async {
    final memoryStore = _MemorySettingsStore();
    final container = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(memoryStore),
        initialSettingsProvider.overrideWithValue(const AppSettings()),
        storageServiceProvider.overrideWithValue(storage),
        updateServiceProvider.overrideWithValue(_FakeUpdateService()),
        appVersionProvider.overrideWithValue(
          const AppVersionInfo(version: '0.1.0', buildNumber: 1),
        ),
      ],
    );
    addTearDown(container.dispose);
    await pumpPage(tester, container);

    await tester.tap(find.text('高级'));
    await tester.pumpAndSettle();

    expect(find.text('评论与交互'), findsOneWidget);
    final toggle = find.byKey(const Key('settings-comment-cloud-link'));
    expect(toggle, findsOneWidget);
    expect(container.read(appSettingsProvider).commentCloudLinkEnabled, isTrue);

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(container.read(appSettingsProvider).commentCloudLinkEnabled, isFalse);
    expect((await memoryStore.load()).commentCloudLinkEnabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR dual-slot card hides params until installed and manages serial lock and uninstall', (
    tester,
  ) async {
    final memoryStore = _MemorySettingsStore();
    final manager = FakePluginManager(installedValue: false)
      ..uninstallFreed = 2048;
    final container = containerFor(store: memoryStore, localAsrManager: manager);
    await pumpPage(
      tester,
      container,
      size: const Size(1120, 720),
      initialTab: 'playback',
    );

    expect(find.text('离线实时字幕'), findsOneWidget);
    expect(find.byKey(const Key('settings-offline-asr-plugin')), findsOneWidget);
    expect(
      find.byKey(const Key('settings-offline-asr-sensevoice-plugin')),
      findsOneWidget,
    );
    expect(find.text('轻量流式（中英）'), findsOneWidget);
    expect(find.text('精准多语种（中/英/日/韩/粤）'), findsOneWidget);
    expect(
      find.byKey(const Key('settings-offline-asr-cpu-badge')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-gpu-badge')),
      findsOneWidget,
    );
    // Parameter section stays hidden while neither package is installed.
    expect(
      find.byKey(const Key('settings-offline-asr-threads')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-language')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-prefer-gpu')),
      findsNothing,
    );
    expect(find.text('下载'), findsNWidgets(2));
    expect(
      find.text('纯 CPU 运行、不占显存 · 逐字低延迟 · 需下载约 132 MB'),
      findsOneWidget,
    );
    expect(
      find.text('Vulkan 加速 · 混说与抗噪更强 · 约 0.5 GB 显存 · 需下载约 250 MB'),
      findsOneWidget,
    );
    for (final visible in tester.widgetList<Text>(find.byType(Text))) {
      final data = visible.data ?? '';
      expect(data.contains('Sidecar'), isFalse);
      expect(data.contains('plugins/asr'), isFalse);
    }
    final asrCard = find
        .ancestor(
          of: find.text('离线实时字幕'),
          matching: find.byType(Container),
        )
        .first;
    expect(
      find.descendant(of: asrCard, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.descendant(of: asrCard, matching: find.byType(ScaleTransition)),
      findsNothing,
    );

    // Installing CPU locks GPU download under the global serial lock.
    await tester.tap(find.byKey(const Key('settings-offline-asr-download')));
    await tester.pump();
    expect(manager.installCalls, 1);
    expect(find.byKey(const Key('settings-offline-asr-progress')), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('等待当前下载完成'), findsOneWidget);
    final gpuDownloadBtn = tester.widget<PiliSettingsButton>(
      find.byKey(const Key('settings-offline-asr-sensevoice-download')),
    );
    expect(gpuDownloadBtn.onPressed, isNull);
    expect(find.textContaining('2.0 MB/s'), findsOneWidget);
    final progressText = tester.widget<Text>(
      find.byKey(const Key('settings-offline-asr-progress')),
    );
    expect(
      progressText.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    await tester.tap(find.byKey(const Key('settings-offline-asr-cancel')));
    await tester.pump();
    expect(manager.cancelCalls, 1);
    expect(find.byKey(const Key('settings-offline-asr-download')), findsOneWidget);

    // CPU-only installed: threads visible, language & GPU switch hidden, integer MB without .0.
    manager.update(() {
      manager.installedValue = true;
      manager.busyValue = false;
      manager.phaseValue = LocalAsrInstallPhase.installed;
      manager.bytesValue = 192937984; // 184.0 MiB
    });
    await tester.pumpAndSettle();
    expect(
      find.text('已安装 · 约 184 MB · 纯 CPU · 0 显存 · 关闭或离页即释放'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('settings-offline-asr-threads')), findsOneWidget);
    expect(
      find.byKey(const Key('settings-offline-asr-language')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-prefer-gpu')),
      findsNothing,
    );
    final uninstallButton = tester.widget<PiliSettingsButton>(
      find.byKey(const Key('settings-offline-asr-uninstall')),
    );
    expect(uninstallButton.variant, PiliSettingsButtonVariant.secondary);
    expect(uninstallButton.hoverDanger, isTrue);

    final threadsRow = find.byKey(const Key('settings-offline-asr-threads'));
    await tester.tap(
      find.descendant(of: threadsRow, matching: find.text('3')),
    );
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).offlineAsrThreads, 3);
    expect((await memoryStore.load()).offlineAsrThreads, 3);

    await tester.tap(find.byKey(const Key('settings-offline-asr-uninstall')));
    await tester.pumpAndSettle();
    expect(find.text('卸载轻量流式（中英）？'), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('settings-offline-asr-uninstall-cancel')),
    );
    await tester.pumpAndSettle();
    expect(manager.uninstallCalls, 0);

    await tester.tap(find.byKey(const Key('settings-offline-asr-uninstall')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('settings-offline-asr-uninstall-confirm')),
    );
    await tester.pumpAndSettle();
    expect(manager.uninstallCalls, 1);
    expect(manager.installedValue, isFalse);
    expect(find.byKey(const Key('settings-offline-asr-threads')), findsNothing);

    // GPU-only installed with preferGpu=true: language & GPU switch visible, threads HIDDEN.
    manager.update(() {
      manager.gpuInstalledValue = true;
      manager.gpuPhaseValue = LocalAsrInstallPhase.installed;
      manager.gpuBytesValue = AsrDistribution.sensevoiceEstimatedInstalledBytes;
    });
    await tester.pumpAndSettle();
    expect(
      find.text('已安装 · 约 296 MB · Vulkan 加速 · 关闭或离页即释放'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-threads')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-language')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-prefer-gpu')),
      findsOneWidget,
    );

    // Turning off GPU acceleration reveals CPU thread row.
    final gpuSwitch = find.descendant(
      of: find.byKey(const Key('settings-offline-asr-prefer-gpu')),
      matching: find.byType(PiliSwitch),
    );
    await tester.ensureVisible(gpuSwitch);
    await tester.pumpAndSettle();
    await tester.tap(gpuSwitch);
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).offlineAsrPreferGpu, isFalse);
    expect((await memoryStore.load()).offlineAsrPreferGpu, isFalse);
    expect(find.byKey(const Key('settings-offline-asr-threads')), findsOneWidget);

    // Choosing default language persists to store and animates the chevron.
    final langMenu = find.byKey(const Key('settings-offline-asr-language-menu'));
    final langChevron = find.descendant(
      of: langMenu,
      matching: find.byType(AnimatedRotation),
    );
    await tester.ensureVisible(langMenu);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(langChevron).turns, 0.0);
    await tester.tap(langMenu);
    await tester.pump();
    expect(tester.widget<AnimatedRotation>(langChevron).turns, 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('asr-lang-ja')));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(langChevron).turns, 0.0);
    expect(
      container.read(appSettingsProvider).offlineAsrDefaultLanguage,
      'ja',
    );
    expect((await memoryStore.load()).offlineAsrDefaultLanguage, 'ja');
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR card shows hydration spinner then installed state without download flash', (
    tester,
  ) async {
    final manager = FakePluginManager(installedValue: true)
      ..hydratingValue = true
      ..bytesValue = 192890440;
    final container = containerFor(localAsrManager: manager);
    await pumpPage(
      tester,
      container,
      size: const Size(1120, 720),
      initialTab: 'playback',
    );
    expect(find.byKey(const Key('settings-offline-asr-loading')), findsOneWidget);
    expect(find.byKey(const Key('settings-offline-asr-download')), findsNothing);
    // Hydrating must not flash the not-installed download button even before
    // the disk scan reveals installed files.
    manager.update(() {
      manager.installedValue = false;
      manager.phaseValue = LocalAsrInstallPhase.hydrating;
    });
    await tester.pump();
    expect(find.byKey(const Key('settings-offline-asr-download')), findsNothing);
    expect(find.byKey(const Key('settings-offline-asr-loading')), findsOneWidget);
    manager.update(() {
      manager.installedValue = true;
      manager.hydratingValue = false;
      manager.phaseValue = LocalAsrInstallPhase.installed;
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-offline-asr-loading')), findsNothing);
    expect(find.byKey(const Key('settings-offline-asr-download')), findsNothing);
    expect(find.textContaining('已安装 · 约 184 MB'), findsOneWidget);
    expect(find.byKey(const Key('settings-offline-asr-threads')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR card shows corrupted state with threads hidden', (
    tester,
  ) async {
    final manager = FakePluginManager(installedValue: false)
      ..brokenValue = true
      ..bytesValue = 104857600;
    final container = containerFor(localAsrManager: manager);
    await pumpPage(
      tester,
      container,
      size: const Size(1120, 720),
      initialTab: 'playback',
    );
    expect(find.textContaining('插件文件不完整，请重新下载'), findsOneWidget);
    expect(find.textContaining('约 100 MB'), findsOneWidget);
    expect(find.byKey(const Key('settings-offline-asr-download')), findsOneWidget);
    expect(find.text('重新下载'), findsOneWidget);
    expect(find.byKey(const Key('settings-offline-asr-threads')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR card shows install error with retry action', (
    tester,
  ) async {
    final manager = FakePluginManager(installedValue: false);
    manager.update(() {
      manager.phaseValue = LocalAsrInstallPhase.error;
      manager.errorCodeValue = 'MANIFEST_FAILED';
      manager.installError = AsrErrorMessages.manifestNotFound;
    });
    final container = containerFor(localAsrManager: manager);
    await pumpPage(
      tester,
      container,
      size: const Size(1120, 720),
      initialTab: 'playback',
    );
    expect(find.text(AsrErrorMessages.manifestNotFound), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('重新下载'), findsNothing);
    await tester.tap(find.byKey(const Key('settings-offline-asr-download')));
    await tester.pump();
    expect(manager.installCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR card never exposes raw DioException text', (
    tester,
  ) async {
    final manager = FakePluginManager(installedValue: false);
    manager.update(() {
      manager.phaseValue = LocalAsrInstallPhase.error;
      manager.errorCodeValue = 'MANIFEST_FAILED';
      manager.installError =
          'DioException [bad response]: This exception was thrown because the response has a status code of 404 and RequestOptions.validateStatus was configured to throw. '
          'Read more: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/404';
    });
    final container = containerFor(localAsrManager: manager);
    await pumpPage(
      tester,
      container,
      size: const Size(1120, 720),
      initialTab: 'playback',
    );
    expect(find.text(AsrErrorMessages.unknown), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      final data = text.data ?? '';
      expect(data.contains('DioException'), isFalse);
      expect(data.contains('RequestOptions'), isFalse);
      expect(data.contains('developer.mozilla.org'), isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR rows follow the shared flexible desktop row layout', (
    tester,
  ) async {
    final manager = FakePluginManager(
      installedValue: true,
      gpuInstalledValue: true,
    );
    final container = containerFor(localAsrManager: manager);
    await pumpPage(
      tester,
      container,
      size: const Size(1280, 800),
      initialTab: 'playback',
    );
    const gap = 20.0;
    const rowWidth = 746.0;
    Finder rowFor(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byKey(const Key('settings-row')),
    );
    Finder labelFor(Finder row) =>
        find.descendant(of: row, matching: find.byKey(const Key('settings-row-label')));
    Finder controlFor(Finder row) => find.descendant(
      of: row,
      matching: find.byKey(const Key('settings-row-control')),
    );
    for (final title in [
      '轻量流式（中英）',
      '精准多语种（中/英/日/韩/粤）',
      '推理 CPU 线程上限',
      '默认识别语种',
      'GPU 硬件加速',
    ]) {
      final row = rowFor(title);
      expect(row, findsOneWidget, reason: title);
      final rowRect = tester.getRect(row);
      final labelRect = tester.getRect(labelFor(row));
      final controlRect = tester.getRect(controlFor(row));
      expect(rowRect.width, closeTo(rowWidth, 0.5), reason: title);
      expect(controlRect.left - labelRect.right, closeTo(gap, 0.5));
      expect(
        labelRect.width,
        closeTo(rowRect.width - gap - controlRect.width, 0.5),
      );
      expect(controlRect.right, closeTo(rowRect.right, 0.5));
    }
    expect(
      tester
          .getSize(
            find.text('推荐 2 线程，调高可加快识别但会增加 CPU 占用'),
          )
          .height,
      lessThan(24),
      reason: 'ASR row subtitle should stay on one natural line on desktop',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('timeshift subtitle stays on one line with the real app font', (
    tester,
  ) async {
    final loader = FontLoader('HarmonyOSSansSC')
      ..addFont(
        rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Regular.ttf'),
      );
    await loader.load();
    final container = containerFor();
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: 'HarmonyOSSansSC',
          ),
          home: const Scaffold(body: SettingsPage(initialTab: 'playback')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final subtitle = find.text('支持暂停与回看 · 约 2 分钟');
    expect(subtitle, findsOneWidget);
    expect(
      tester.getSize(subtitle).height,
      lessThan(24),
      reason: 'real-font layout must not orphan-wrap the trailing 钟 glyph',
    );
    final row = find.ancestor(
      of: find.text('时移缓存'),
      matching: find.byKey(const Key('settings-row')),
    );
    final control = find.descendant(
      of: row,
      matching: find.byKey(const Key('settings-row-control')),
    );
    final label = find.descendant(
      of: row,
      matching: find.byKey(const Key('settings-row-label')),
    );
    final rowRect = tester.getRect(row);
    final labelRect = tester.getRect(label);
    final controlRect = tester.getRect(control);
    expect(controlRect.left - labelRect.right, closeTo(20.0, 0.5));
    expect(labelRect.width, closeTo(rowRect.width - 20.0 - controlRect.width, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline ASR translation toggles persist and keep API key out of settings.json', (
    tester,
  ) async {
    final memoryStore = _MemorySettingsStore();
    final secretStore = _MemorySecretStore();
    final manager = FakePluginManager(
      installedValue: true,
      gpuInstalledValue: true,
    );
    final container = containerFor(
      store: memoryStore,
      localAsrManager: manager,
      secretStore: secretStore,
    );
    await pumpPage(tester, container, initialTab: 'playback');

    final translateRow = find.byKey(
      const Key('settings-offline-asr-translate-enabled'),
    );
    await tester.ensureVisible(translateRow);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings-offline-asr-translate-subpanel')),
      findsNothing,
    );
    expect(find.byKey(const Key('settings-offline-asr-bilingual')), findsNothing);

    await tester.tap(
      find.descendant(of: translateRow, matching: find.byType(PiliSwitch)),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).offlineAsrTranslateEnabled,
      isTrue,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-translate-subpanel')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings-offline-asr-bilingual')),
      findsOneWidget,
    );

    final bilingualRow = find.byKey(const Key('settings-offline-asr-bilingual'));
    await tester.ensureVisible(bilingualRow);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: bilingualRow, matching: find.byType(PiliSwitch)),
    );
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).offlineAsrBilingual, isFalse);

    final keyField = find.byKey(const Key('settings-translator-api-key'));
    await tester.ensureVisible(keyField);
    await tester.pumpAndSettle();
    await tester.enterText(keyField, 'sk-demo-encrypted-9876');
    await tester.tap(find.byKey(const Key('settings-translator-key-save')));
    await tester.pumpAndSettle();

    expect(secretStore.stored, 'sk-demo-encrypted-9876');
    final savedJson = (await memoryStore.load()).toJson().toString();
    expect(savedJson, isNot(contains('sk-demo-encrypted')));
    expect(find.textContaining('sk-••••9876'), findsOneWidget);
    expect(find.textContaining('sk-demo-encrypted-9876'), findsNothing);

    // Clear removes the secret cleanly.
    await tester.tap(find.byKey(const Key('settings-translator-key-clear')));
    await tester.pumpAndSettle();
    expect(secretStore.stored, isNull);

    // DeepSeek model selector exposes current V4.1 Flash and V4 Pro handles.
    final modelMenu = find.byKey(const Key('settings-translator-model-menu'));
    await tester.ensureVisible(modelMenu);
    await tester.pumpAndSettle();
    await tester.tap(modelMenu);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('translator-model-deepseek-flash')), findsOneWidget);
    expect(find.byKey(const Key('translator-model-deepseek-v4-pro')), findsOneWidget);
    await tester.tap(find.byKey(const Key('translator-model-deepseek-v4-pro')));
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).offlineAsrTranslateModel,
      'deepseek-v4-pro',
    );

    // Legacy deepseek-chat migrates cleanly to deepseek-flash on decode.
    final migrated = AppSettings.fromJson(const {
      'offlineAsrTranslateProvider': 'deepseek',
      'offlineAsrTranslateModel': 'deepseek-chat',
    });
    expect(migrated.offlineAsrTranslateModel, 'deepseek-flash');

    // Turning off 显示译文 smoothly collapses the sub-section away.
    await tester.ensureVisible(translateRow);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: translateRow, matching: find.byType(PiliSwitch)),
    );
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings-offline-asr-translate-subpanel')),
      findsNothing,
    );
    expect(find.byKey(const Key('settings-offline-asr-bilingual')), findsNothing);
    expect(
      find.byKey(const Key('settings-translator-model-menu')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}

class _MemorySecretStore implements SecretStore {
  String? stored;

  @override
  bool get isAvailable => true;

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String value) async {
    stored = value.trim();
  }

  @override
  Future<void> clear() async {
    stored = null;
  }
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
