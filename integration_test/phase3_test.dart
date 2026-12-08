import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/active_player_registry.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/ui/widgets/danmaku_waveform.dart';
import 'package:bilipure/ui/widgets/filmstrip_preview.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart'
    show DockPopoverType, StealthProgressBar;
import 'package:bilipure/ui/widgets/comment_tile.dart';
import 'package:bilipure/ui/widgets/player_feedback.dart';
import 'package:bilipure/utils/keyboard_focus.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('player route plays a real DASH video', (tester) async {
    MediaKit.ensureInitialized();
    final desktop = DesktopWindow.initialize();
    final cookies = CookieService(CookieJar());
    final client = BiliDioClient(cookies: cookies);
    await client.initialize();
    final popular = await client.dio.get<Map<String, dynamic>>(
      '/x/web-interface/popular',
      queryParameters: {'ps': 10, 'pn': 1},
    );
    final list = popular.data?['data']?['list'];
    String? bvid;
    if (list is List) {
      final candidates = <Map>[];
      for (final item in list) {
        if (item is! Map) continue;
        final candidate = item['bvid'];
        final dimension = item['dimension'];
        final stat = item['stat'];
        final landscape =
            dimension is! Map ||
            (dimension['width'] is num &&
                dimension['height'] is num &&
                (dimension['width'] as num) >= (dimension['height'] as num));
        final danmaku = stat is Map && stat['danmaku'] is num
            ? (stat['danmaku'] as num).toInt()
            : 0;
        if (candidate is String &&
            candidate.isNotEmpty &&
            landscape &&
            danmaku > 0) {
          candidates.add(item);
        }
      }
      final playback = BiliPlaybackService(client);
      for (final item in candidates) {
        final candidate = item['bvid'];
        final cid = item['cid'];
        if (candidate is! String || cid is! int || cid <= 0) continue;
        try {
          final comments = await playback.fetchDanmaku(cid);
          if (comments.isNotEmpty) {
            bvid = candidate;
            break;
          }
        } catch (_) {
          continue;
        }
      }
      bvid ??= list
          .whereType<Map>()
          .map((item) => item['bvid'])
          .whereType<String>()
          .firstOrNull;
    }
    if (bvid == null) throw StateError('热门列表没有 BV 号');

    final key = GlobalKey();
    final settingsDirectory = await Directory.systemTemp.createTemp(
      'bilipure-phase3-settings-',
    );
    addTearDown(() async {
      if (await settingsDirectory.exists()) {
        await settingsDirectory.delete(recursive: true);
      }
    });
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        biliClientProvider.overrideWith((ref) async => client),
        accountProvider.overrideWith(_AnonymousAccount.new),
        settingsStoreProvider.overrideWithValue(
          SettingsStore(directory: settingsDirectory),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(client.close);
    addTearDown(() => desktop.setFullScreen(false));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(key: key, child: const BiliPureApp()),
      ),
    );
    desktop.show();
    await tester.pumpAndSettle();

    final routerContext = tester.element(
      find.byKey(const Key('global-search')),
    );
    GoRouter.of(routerContext).go('/player?bvid=$bvid');
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    Future<void> waitFor(bool Function() condition, String label) async {
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          stdout.writeln('timeout texts: ${visibleTexts(tester)}');
          throw StateError('等待超时：$label');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await waitFor(
      () =>
          find.byKey(const Key('player-video')).evaluate().isNotEmpty &&
          find.byKey(const Key('player-position')).evaluate().isNotEmpty,
      '播放器就绪',
    );
    String positionText() =>
        tester.widget<Text>(find.byKey(const Key('player-position'))).data ??
        '';
    String currentTimeText() => positionText().split(' / ').first.trim();
    await waitFor(() => currentTimeText() != '00:00', '播放位置前进');
    final videoController = ActivePlayerRegistry.session!.videoController!;
    final native = videoController.player.platform! as NativePlayer;
    expect(await native.getProperty('vo'), 'libmpv');
    var frameRendered = false;
    final firstFrame = videoController.waitUntilFirstFrameRendered.then((_) {
      frameRendered = true;
    });
    await waitFor(() => frameRendered, '应用内视频纹理首帧');
    await firstFrame;
    expect(videoController.rect.value!.width, greaterThan(0));
    expect(videoController.rect.value!.height, greaterThan(0));
    expect(find.text('视频加载失败'), findsNothing);
    expect(find.byKey(const Key('player-shader')), findsOneWidget);
    expect(find.byKey(const Key('player-quality')), findsOneWidget);
    await waitFor(
      () => find.byType(DanmakuWaveform).evaluate().isNotEmpty,
      'danmaku waveform',
    );
    await waitFor(
      () => ActivePlayerRegistry.session!.comments.isNotEmpty,
      '弹幕解析',
    );
    expect(ActivePlayerRegistry.session!.danmakuError, isNull);

    const captureDir = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
    if (captureDir.isNotEmpty) {
      await Directory(captureDir).create(recursive: true);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-playing.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    stdout.writeln('phase3-ui bvid=$bvid position=${positionText()}');
    bool playbackGlyphPlaying() => tester
        .widget<PlayPauseGlyph>(find.byKey(const Key('player-play-glyph')))
        .playing;
    final videoCenter = tester.getCenter(find.byKey(const Key('player-video')));
    final session = ActivePlayerRegistry.session!;
    await waitFor(() => session.videoShot != null, 'video shot');
    expect(find.byKey(const Key('video-detail')), findsOneWidget);
    expect(find.byKey(const Key('video-detail-title')), findsOneWidget);
    expect(find.byKey(const Key('video-detail-meta')), findsOneWidget);
    expect(find.byKey(const Key('video-detail-owner')), findsOneWidget);
    expect(find.byKey(const Key('video-detail-actions')), findsOneWidget);
    for (final key in [
      'video-like',
      'video-coin',
      'video-favorite',
      'video-share',
      'video-cache',
      'video-follow',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    await tester.ensureVisible(find.byKey(const Key('video-like')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('video-like')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('请先登录后再操作'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.ensureVisible(find.byKey(const Key('player-video')));
    await tester.pump(const Duration(milliseconds: 400));
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-detail.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    expect(playbackGlyphPlaying(), isTrue);
    await session.togglePlay();
    await waitFor(() => !session.playing, 'pause');
    await tester.pump(const Duration(milliseconds: 200));
    expect(playbackGlyphPlaying(), isFalse);
    await session.togglePlay();
    await waitFor(() => session.playing, 'resume');
    await tester.pump(const Duration(milliseconds: 200));
    expect(playbackGlyphPlaying(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await waitFor(() => !session.playing, 'pause by frame shortcut');
    await tester.pump(const Duration(milliseconds: 500));
    final steppedBack = session.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.period);
    await waitFor(
      () => session.position > steppedBack,
      'forward frame shortcut',
    );

    final volumeBefore = session.volume;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 80));
    expect(session.volume, closeTo((volumeBefore - 5).clamp(0, 100), 0.01));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump(const Duration(milliseconds: 80));
    expect(session.volume, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump(const Duration(milliseconds: 80));
    expect(session.volume, closeTo((volumeBefore - 5).clamp(0, 100), 0.01));
    expect(find.byKey(const Key('player-osd-overlay')), findsOneWidget);

    await tester.tap(find.byKey(const Key('danmaku-input')));
    await tester.pump();
    expect(isEditableTextFocused(), isTrue);
    final danmakuField = tester.widget<TextField>(
      find.byKey(const Key('danmaku-input')),
    );
    final danmakuController = danmakuField.controller!;
    await tester.enterText(find.byKey(const Key('danmaku-input')), 'ab');
    await tester.pump();
    danmakuController.selection = const TextSelection.collapsed(offset: 2);
    final volumeWhileTyping = session.volume;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(danmakuController.selection.baseOffset, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      session.volume,
      closeTo(volumeWhileTyping, 0.01),
      reason: 'arrows and Space belong to the focused editor',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('global-search')), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tapAt(videoCenter);
    await waitFor(() => session.playing, 'resume after input focus');
    final volumeAfterCanvas = session.volume;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      session.volume,
      closeTo((volumeAfterCanvas - 5).clamp(0, 100), 0.01),
      reason: 'clicking the canvas restores player shortcuts',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('global-search')), findsNothing);
    expect(desktop.isFullScreen, isFalse);
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-monitor.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('global-search')), findsOneWidget);

    // Long-pressing arrows after scrolling the comments must only adjust the
    // volume: no focus traversal, no comment-list scroll, no button selection.
    expect(session.playing, isTrue);
    final commentList = find.byKey(
      PageStorageKey('player-comments-${session.video?.aid ?? 0}'),
    );
    expect(commentList, findsOneWidget);
    final commentScrollable = find.descendant(
      of: commentList,
      matching: find.byType(Scrollable),
    );
    expect(commentScrollable, findsOneWidget);
    final commentPosition = tester
        .state<ScrollableState>(commentScrollable)
        .position;
    if (commentPosition.maxScrollExtent > 0) {
      commentPosition.jumpTo(
        commentPosition.maxScrollExtent.clamp(0.0, 180.0),
      );
      await tester.pump();
    }
    final scrollBefore = commentPosition.pixels;
    final focusBefore = FocusManager.instance.primaryFocus;
    final volumeBeforeLongPress = session.volume;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      session.volume,
      closeTo((volumeBeforeLongPress - 15).clamp(0, 100), 0.01),
    );
    expect(FocusManager.instance.primaryFocus, same(focusBefore));
    expect(commentPosition.pixels, scrollBefore);

    final playingBeforeSpace = session.playing;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await waitFor(
      () => session.playing != playingBeforeSpace,
      'space toggles playback',
    );
    expect(FocusManager.instance.primaryFocus, same(focusBefore));
    expect(commentPosition.pixels, scrollBefore);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await waitFor(
      () => session.playing == playingBeforeSpace,
      'space restores playback',
    );

    final sessionForShaders = ActivePlayerRegistry.session!;
    expect(sessionForShaders.danmakuError, isNull);
    await tester.tap(find.byKey(const Key('player-shader')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Anime4K'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('着色器应用失败'), findsNothing);
    final animeChain = await native.getProperty('glsl-shaders');
    final vsrActive = sessionForShaders.rtxVsr;
    final skippedHeavy =
        sessionForShaders.shaderNotice?.contains('跳过放大') == true;
    if (vsrActive) {
      expect(animeChain, isEmpty);
      expect(sessionForShaders.shaderNotice, contains('RTX VSR'));
    } else if (skippedHeavy) {
      expect(animeChain, isNotEmpty);
      expect(animeChain, contains('CAS-scaled'));
      expect(animeChain, isNot(contains('Anime4K_Upscale_CNN_x2_VL.glsl')));
    } else {
      expect(animeChain, isNotEmpty);
      expect(animeChain, contains('Anime4K_Clamp_Highlights.glsl'));
      expect(animeChain, contains('Anime4K_Restore_CNN_VL.glsl'));
      expect(animeChain, contains('Anime4K_Upscale_CNN_x2_VL.glsl'));
    }
    final firstHwdec = await native.getProperty('hwdec-current');
    final videoRect = tester.getRect(find.byKey(const Key('player-video')));
    final osdWidth = int.tryParse(await native.getProperty('osd-width')) ?? 0;
    debugPrint(
      'phase3 shader hwdec-current=$firstHwdec '
      'osdWidth=$osdWidth viewportWidth=${videoRect.width} '
      'notice=${sessionForShaders.shaderNotice}',
    );
    expect(firstHwdec, isNotEmpty);
    expect(
      osdWidth,
      lessThanOrEqualTo(
        (videoRect.width * tester.view.devicePixelRatio).ceil() + 2,
      ),
    );
    expect(
      File(sessionForShaders.shaders.pathFor('Anime4K_Restore_CNN_VL.glsl')!)
          .existsSync(),
      isTrue,
    );
    expect(
      File(
        sessionForShaders.shaders.pathFor('Anime4K_AutoDownscalePre_x2.glsl')!,
      ).existsSync(),
      isTrue,
    );
    await tester.tap(find.byKey(const Key('player-shader')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('FSR + CAS'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('着色器应用失败'), findsNothing);
    expect(find.textContaining('解码/渲染设置应用失败'), findsNothing);
    final fsrChain = await native.getProperty('glsl-shaders');
    if (vsrActive) {
      expect(fsrChain, isEmpty);
    } else {
      expect(fsrChain, contains('CAS-scaled-'));
      if (!skippedHeavy) expect(fsrChain, contains('FSR.glsl'));
    }
    final secondHwdec = await native.getProperty('hwdec-current');
    debugPrint('phase3 fsr hwdec-current=$secondHwdec');
    expect(secondHwdec, isNotEmpty);

    // Popovers must sit above the whole dock, and tapping the video closes
    // them without toggling playback.
    await tester.tap(find.byKey(const Key('player-shader')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    final popover = tester.getRect(
      find.byKey(const ValueKey(DockPopoverType.shader)),
    );
    final dock = tester.getRect(find.byKey(const Key('player-dock')));
    expect(popover.bottom, lessThanOrEqualTo(dock.top - 5.5));
    final playingBeforePopoverTap = sessionForShaders.playing;
    await tester.tapAt(videoCenter);
    await tester.pump(const Duration(milliseconds: 250));
    expect(sessionForShaders.playing, playingBeforePopoverTap);
    expect(find.text('自动匹配 (推荐)'), findsNothing);

    expect(find.byKey(const Key('global-search')), findsOneWidget);
    if (!desktop.isMaximized) {
      desktop.maximize();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(desktop.isMaximized, isTrue);
    final videoBeforeFullscreen = tester.element(
      find.byKey(const Key('player-video')),
    );
    final sessionBeforeFullscreen = ActivePlayerRegistry.session;
    await tester.tap(find.byKey(const Key('player-fullscreen')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(desktop.isFullScreen, isTrue);
    expect(find.byKey(const Key('global-search')), findsNothing);
    expect(find.byKey(const Key('player-fullscreen')), findsOneWidget);
    expect(
      identical(
        videoBeforeFullscreen,
        tester.element(find.byKey(const Key('player-video'))),
      ),
      isTrue,
    );
    expect(
      identical(sessionBeforeFullscreen, ActivePlayerRegistry.session),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const Key('player-controls-opacity')),
          )
          .opacity,
      0,
    );
    await tester.tapAt(videoCenter);
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const Key('player-controls-opacity')),
          )
          .opacity,
      1,
    );
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-fullscreen.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 600));
    expect(desktop.isFullScreen, isFalse);
    expect(desktop.isMaximized, isTrue);
    expect(find.byKey(const Key('global-search')), findsOneWidget);
    expect(
      identical(
        videoBeforeFullscreen,
        tester.element(find.byKey(const Key('player-video'))),
      ),
      isTrue,
    );

    // A rapid second press must be absorbed by the controller mutex instead
    // of racing the native resize or losing the title bar.
    await tester.tap(find.byKey(const Key('player-fullscreen')));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.byKey(const Key('player-fullscreen')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(desktop.isFullScreen, isTrue);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('player-fullscreen')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(desktop.isFullScreen, isFalse);
    expect(desktop.isMaximized, isTrue);

    desktop.maximize();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('player-tab-pool')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('danmaku-pool-list')), findsOneWidget);
    expect(find.byKey(const Key('danmaku-pool-like')), findsNothing);
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-pool.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    await tester.tap(find.byKey(const Key('player-tab-comments')));
    await tester.pump();
    await waitFor(
      () =>
          find.byType(CommentTile).evaluate().isNotEmpty ||
          find.text('暂无评论').evaluate().isNotEmpty,
      '评论加载',
    );
    if (find.byType(CommentTile).evaluate().isNotEmpty) {
      expect(
        find.byKey(const Key('comment-quick-reply')).evaluate(),
        isNotEmpty,
      );
    }
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-comments.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final progress = tester.getRect(find.byType(StealthProgressBar));
    await mouse.moveTo(
      Offset(progress.left + progress.width * 0.62, progress.center.dy),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(FilmstripPreview), findsOneWidget);
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-filmstrip.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    await mouse.moveTo(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byKey(const Key('player-tab-info')));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('相关推荐'),
      220,
      scrollable: find.descendant(
        of: find.byKey(const Key('player-info-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pump();
    await waitFor(
      () =>
          find.byKey(const Key('player-related-list')).evaluate().isNotEmpty ||
          find.text('相关推荐加载失败').evaluate().isNotEmpty,
      '相关推荐加载',
    );
    expect(find.byKey(const Key('player-related-list')), findsOneWidget);
    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-related.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    await tester.tap(find.byKey(const Key('player-tab-comments')));
    await tester.pump();

    if (captureDir.isNotEmpty) {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/phase3-ui-maximized.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    desktop.toggleMaximize();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 4)));
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

String visibleTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
    .where((text) => text.trim().isNotEmpty)
    .join(' | ');
