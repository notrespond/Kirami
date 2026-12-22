import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_hold_boost_controller.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/ui/widgets/player_speed_boost_badge.dart';
import 'package:bilipure/utils/keyboard_focus.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

KeyDownEvent _keyDown(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) {
  return KeyDownEvent(
    physicalKey: physical,
    logicalKey: logical,
    timeStamp: Duration.zero,
  );
}

KeyRepeatEvent _keyRepeat(
  LogicalKeyboardKey logical,
  PhysicalKeyboardKey physical,
) {
  return KeyRepeatEvent(
    physicalKey: physical,
    logicalKey: logical,
    timeStamp: const Duration(milliseconds: 120),
  );
}

KeyUpEvent _keyUp(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) {
  return KeyUpEvent(
    physicalKey: physical,
    logicalKey: logical,
    timeStamp: const Duration(milliseconds: 300),
  );
}

void main() {
  test('isTargetKey accepts arrowRight and numpad6 only', () {
    expect(
      PlayerHoldBoostController.isTargetKey(LogicalKeyboardKey.arrowRight),
      isTrue,
    );
    expect(
      PlayerHoldBoostController.isTargetKey(LogicalKeyboardKey.numpad6),
      isTrue,
    );
    expect(
      PlayerHoldBoostController.isTargetKey(LogicalKeyboardKey.digit6),
      isFalse,
    );
    expect(
      PlayerHoldBoostController.isTargetKey(LogicalKeyboardKey.arrowLeft),
      isFalse,
    );
    expect(
      PlayerHoldBoostController.isTargetKey(LogicalKeyboardKey.space),
      isFalse,
    );
  });

  testWidgets('custom keyMatcher supports rebound hold-boost keys', (
    tester,
  ) async {
    var rate = 1.0;
    var shortSeeks = 0;
    final controller = PlayerHoldBoostController(
      readRate: () => rate,
      applyRate: (next) => rate = next,
      onShortSeek: () => shortSeeks++,
      canBoost: () => true,
      keyMatcher: (key) => key == LogicalKeyboardKey.keyL,
    );
    addTearDown(controller.dispose);

    expect(
      controller.handleKeyEvent(
        _keyDown(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
        inputFocused: false,
      ),
      isFalse,
    );
    expect(
      controller.handleKeyEvent(
        _keyDown(LogicalKeyboardKey.keyL, PhysicalKeyboardKey.keyL),
        inputFocused: false,
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.isBoosting, isTrue);
    expect(rate, 2.0);
    expect(
      controller.handleKeyEvent(
        _keyUp(LogicalKeyboardKey.keyL, PhysicalKeyboardKey.keyL),
        inputFocused: false,
      ),
      isTrue,
    );
    expect(controller.isBoosting, isFalse);
    expect(rate, 1.0);
    expect(shortSeeks, 0);
  });

  testWidgets('short press seeks +5s once for arrowRight and numpad6', (
    tester,
  ) async {
    var rate = 1.0;
    var shortSeeks = 0;
    final controller = PlayerHoldBoostController(
      readRate: () => rate,
      applyRate: (next) => rate = next,
      onShortSeek: () => shortSeeks++,
      canBoost: () => true,
    );
    addTearDown(controller.dispose);

    for (final pair in [
      (LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
      (LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
    ]) {
      final before = shortSeeks;
      expect(
        controller.handleKeyEvent(
          _keyDown(pair.$1, pair.$2),
          inputFocused: false,
        ),
        isTrue,
      );
      // KeyDown does not seek prematurely before 260 ms threshold is tested.
      expect(shortSeeks, before);
      expect(controller.isBoosting, isFalse);

      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.isBoosting, isFalse);

      expect(
        controller.handleKeyEvent(
          _keyUp(pair.$1, pair.$2),
          inputFocused: false,
        ),
        isTrue,
      );
      expect(shortSeeks, before + 1);
      expect(rate, 1.0);
      expect(controller.isBoosting, isFalse);
      expect(controller.isRightKeyDown, isFalse);
    }
  });

  testWidgets(
    'long press >= 260ms swallows repeats, boosts to 2.0x/3.0x and restores exact rate',
    (tester) async {
      var rate = 1.25;
      var shortSeeks = 0;
      final appliedRates = <double>[];
      final controller = PlayerHoldBoostController(
        readRate: () => rate,
        applyRate: (next) {
          rate = next;
          appliedRates.add(next);
        },
        onShortSeek: () => shortSeeks++,
        canBoost: () => true,
      );
      addTearDown(controller.dispose);

      // Hold arrowRight past 260 ms from 1.25x -> 2.0x.
      expect(
        controller.handleKeyEvent(
          _keyDown(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: false,
        ),
        isTrue,
      );
      // Duplicate KeyDown & KeyRepeat events must be swallowed without seeking.
      expect(
        controller.handleKeyEvent(
          _keyDown(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: false,
        ),
        isTrue,
      );
      expect(
        controller.handleKeyEvent(
          _keyRepeat(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: false,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 259));
      expect(controller.isBoosting, isFalse);
      expect(rate, 1.25);

      await tester.pump(const Duration(milliseconds: 2));
      expect(controller.isBoosting, isTrue);
      expect(controller.activeBoostRate, 2.0);
      expect(rate, 2.0);
      expect(appliedRates, [2.0]);

      // Repeats during boost do not short-seek or double-apply rate.
      expect(
        controller.handleKeyEvent(
          _keyRepeat(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: false,
        ),
        isTrue,
      );
      expect(shortSeeks, 0);

      // Releasing restores 1.25x and never executes a short seek.
      expect(
        controller.handleKeyEvent(
          _keyUp(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
          inputFocused: false,
        ),
        isTrue,
      );
      expect(controller.isBoosting, isFalse);
      expect(controller.activeBoostRate, isNull);
      expect(rate, 1.25);
      expect(shortSeeks, 0);

      // Now test 2.0x -> 3.0x using numpad6.
      rate = 2.0;
      appliedRates.clear();
      expect(
        controller.handleKeyEvent(
          _keyDown(LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
          inputFocused: false,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 265));
      expect(controller.isBoosting, isTrue);
      expect(controller.activeBoostRate, 3.0);
      expect(rate, 3.0);
      expect(appliedRates, [3.0]);

      expect(
        controller.handleKeyEvent(
          _keyUp(LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
          inputFocused: false,
        ),
        isTrue,
      );
      expect(rate, 2.0);
      expect(controller.isBoosting, isFalse);
      expect(shortSeeks, 0);
    },
  );

  testWidgets(
    'modifiers and text input focus are ignored and cancel active boost cleanly',
    (tester) async {
      var rate = 1.5;
      var shortSeeks = 0;
      final controller = PlayerHoldBoostController(
        readRate: () => rate,
        applyRate: (next) => rate = next,
        onShortSeek: () => shortSeeks++,
        canBoost: () => true,
      );
      addTearDown(controller.dispose);

      // KeyDown with modifiers held -> ignored cleanly.
      expect(
        controller.handleKeyEvent(
          _keyDown(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: false,
          hasModifiers: true,
        ),
        isFalse,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.isBoosting, isFalse);
      expect(rate, 1.5);
      expect(shortSeeks, 0);

      // Text input focused -> ignored cleanly without seeking or boosting.
      expect(
        controller.handleKeyEvent(
          _keyDown(LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
          inputFocused: true,
        ),
        isFalse,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.isBoosting, isFalse);
      expect(rate, 1.5);

      // Enter boost cleanly, then simulate focus jumping into EditableText.
      expect(
        controller.handleKeyEvent(
          _keyDown(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: false,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 265));
      expect(controller.isBoosting, isTrue);
      expect(rate, 2.0);

      expect(
        controller.handleKeyEvent(
          _keyUp(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
          inputFocused: true,
        ),
        isFalse,
      );
      expect(controller.isBoosting, isFalse);
      expect(rate, 1.5);
      expect(shortSeeks, 0);
    },
  );

  testWidgets('cancelAndRestore cancels pending timer and active boost safely', (
    tester,
  ) async {
    var rate = 1.0;
    var shortSeeks = 0;
    final controller = PlayerHoldBoostController(
      readRate: () => rate,
      applyRate: (next) => rate = next,
      onShortSeek: () => shortSeeks++,
      canBoost: () => true,
    );
    addTearDown(controller.dispose);

    // Cancel before threshold: timer never fires, keyUp afterwards returns false.
    controller.handleKeyEvent(
      _keyDown(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
      inputFocused: false,
    );
    await tester.pump(const Duration(milliseconds: 100));
    controller.cancelAndRestore();
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.isBoosting, isFalse);
    expect(rate, 1.0);
    expect(
      controller.handleKeyEvent(
        _keyUp(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
        inputFocused: false,
      ),
      isFalse,
    );
    expect(shortSeeks, 0);

    // Cancel during active boost: immediately restores original rate.
    controller.handleKeyEvent(
      _keyDown(LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
      inputFocused: false,
    );
    await tester.pump(const Duration(milliseconds: 270));
    expect(controller.isBoosting, isTrue);
    expect(rate, 2.0);

    controller.cancelAndRestore();
    expect(controller.isBoosting, isFalse);
    expect(rate, 1.0);
    expect(shortSeeks, 0);
  });

  test('PlayerSession and AnimePlaybackSession allow up to 3.0x rate', () async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final videoSession = PlayerSession(service: BiliPlaybackService(client));
    final animeSession = AnimePlaybackSession();
    addTearDown(() {
      videoSession.dispose();
      client.close();
      animeSession.dispose();
    });

    await videoSession.setRate(3.0);
    expect(videoSession.rate, 3.0);
    await videoSession.setRate(4.5);
    expect(videoSession.rate, 3.0);

    await animeSession.setRate(3.0);
    expect(animeSession.rate, 3.0);
    await animeSession.setRate(4.5);
    expect(animeSession.rate, 3.0);
  });

  testWidgets(
    'PlayerSpeedBoostBadge obeys M3E constraints and avoids top chrome overlap',
    (tester) async {
      var rate = 1.0;
      final controller = PlayerHoldBoostController(
        readRate: () => rate,
        applyRate: (next) => rate = next,
        onShortSeek: () {},
        canBoost: () => true,
      );
      addTearDown(controller.dispose);

      final topOffset = ValueNotifier<double>(22.0);
      addTearDown(topOffset.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder<double>(
                  valueListenable: topOffset,
                  builder: (context, offset, _) => PlayerSpeedBoostBadge(
                    controller: controller,
                    topOffset: offset,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      // Hidden initially.
      var opacity = tester.widget<AnimatedOpacity>(
        find.byType(AnimatedOpacity),
      );
      expect(opacity.opacity, 0.0);

      // Hold past 260 ms -> 2.0x badge fades in.
      controller.handleKeyEvent(
        _keyDown(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
        inputFocused: false,
      );
      await tester.pump(const Duration(milliseconds: 265));
      await tester.pump(const Duration(milliseconds: 140));

      opacity = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
      expect(opacity.opacity, 1.0);
      expect(find.text('2.0x 倍速播放中'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlayerSpeedBoostBadge),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(PlayerSpeedBoostBadge),
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );

      final label = tester.widget<Text>(find.text('2.0x 倍速播放中'));
      expect(label.style?.fontWeight, FontWeight.w500);
      expect(
        label.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );

      // Shifting topOffset to clear fullscreen top bar moves Positioned top.
      topOffset.value = 68.0;
      await tester.pump();
      final positioned = tester.widget<Positioned>(find.byType(Positioned));
      expect(positioned.top, 68.0);

      // Release restores original rate and hides badge cleanly.
      controller.handleKeyEvent(
        _keyUp(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
        inputFocused: false,
      );
      await tester.pumpAndSettle();
      opacity = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
      expect(opacity.opacity, 0.0);
    },
  );

  testWidgets(
    'real EditableText focus & app lifecycle restore active hold boost cleanly',
    (tester) async {
      var rate = 1.0;
      late PlayerHoldBoostController controller;
      final inputNode = FocusNode();
      addTearDown(inputNode.dispose);

      controller = PlayerHoldBoostController(
        readRate: () => rate,
        applyRate: (next) => rate = next,
        onShortSeek: () {},
        canBoost: () => !isEditableTextFocused(),
      );
      addTearDown(controller.dispose);

      void onFocusChanged() {
        if (isEditableTextFocused()) controller.cancelAndRestore();
      }

      FocusManager.instance.addListener(onFocusChanged);
      addTearDown(() => FocusManager.instance.removeListener(onFocusChanged));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextField(focusNode: inputNode),
          ),
        ),
      );

      // Trigger active boost while nothing EditableText is focused.
      controller.handleKeyEvent(
        _keyDown(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
        inputFocused: isEditableTextFocused(),
      );
      await tester.pump(const Duration(milliseconds: 270));
      expect(controller.isBoosting, isTrue);
      expect(rate, 2.0);

      // Focusing a comment/danmaku TextField immediately cancels and restores.
      inputNode.requestFocus();
      await tester.pump();
      expect(isEditableTextFocused(), isTrue);
      expect(controller.isBoosting, isFalse);
      expect(rate, 1.0);

      // Typing arrowRight or numpad6 inside the focused TextField is ignored.
      expect(
        controller.handleKeyEvent(
          _keyDown(
            LogicalKeyboardKey.arrowRight,
            PhysicalKeyboardKey.arrowRight,
          ),
          inputFocused: isEditableTextFocused(),
        ),
        isFalse,
      );
      expect(
        controller.handleKeyEvent(
          _keyDown(LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
          inputFocused: isEditableTextFocused(),
        ),
        isFalse,
      );

      // Unfocus and test lifecycle pause guard.
      inputNode.unfocus();
      await tester.pump();
      controller.handleKeyEvent(
        _keyDown(LogicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad6),
        inputFocused: isEditableTextFocused(),
      );
      await tester.pump(const Duration(milliseconds: 270));
      expect(controller.isBoosting, isTrue);
      expect(rate, 2.0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      controller.cancelAndRestore();
      await tester.pump();
      expect(controller.isBoosting, isFalse);
      expect(rate, 1.0);
    },
  );
}
