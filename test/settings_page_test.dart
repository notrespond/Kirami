import 'dart:io';
import 'dart:math' as math;

import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/update/app_version.dart';
import 'package:bilipure/features/settings/widgets/pili_about_hero.dart';
import 'package:bilipure/core/storage/storage_service.dart';
import 'package:bilipure/core/update/update_service.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/storage_provider.dart';
import 'package:bilipure/providers/update_provider.dart';
import 'package:bilipure/ui/pages/settings/settings_page.dart';
import 'package:bilipure/ui/widgets/bili_switch.dart';
import 'package:bilipure/ui/widgets/pili_switch.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

  ProviderContainer containerFor({AppSettings initial = const AppSettings()}) {
    final store = SettingsStore(directory: directory);
    final container = ProviderContainer(
      overrides: [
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
    expect(find.text('清晰度记忆'), findsOneWidget);
    expect(find.text('已记忆'), findsOneWidget);
    expect(find.byKey(const Key('settings-shader-tier')), findsOneWidget);
    expect(find.text('4K 120帧'), findsNothing);
    expect(find.text('1080P 60帧'), findsNothing);

    await tester.tap(find.byKey(const Key('settings-shader-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shader-profile-off')));
    await tester.pumpAndSettle();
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

  testWidgets('anime tab keeps sniff, Bangumi and proxy', (tester) async {
    final container = containerFor();
    await pumpPage(tester, container);

    await tester.tap(find.text('看番'));
    await tester.pumpAndSettle();
    expect(find.text('番剧与元数据'), findsOneWidget);
    expect(find.text('动态嗅探（实验）'), findsOneWidget);
    expect(find.text('使用 Bangumi 元数据'), findsOneWidget);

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

    await tester.tap(find.byKey(const Key('settings-rtx-vsr')));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).rtxVsr, isTrue);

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
    expect(tester.takeException(), isNull);
  });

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
