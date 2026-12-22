import 'dart:async';

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/ui/widgets/danmaku_input_bar.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('danmaku input keeps toggle, tune and input without style menu', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(() {
      session.dispose();
      client.close();
    });
    var toggled = false;
    var settingsOpened = false;
    final settingsKey = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 80),
              child: AnchoredDanmakuBar(
                session: session,
                maxInputWidth: 300,
                allowInput: true,
                settingsOpen: false,
                settingsKey: settingsKey,
                onToggle: () => toggled = true,
                onOpenSettings: () => settingsOpened = true,
                onInputFocusChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发个友善的弹幕...'), findsOneWidget);
    expect(find.byKey(const Key('danmaku-style-button')), findsNothing);
    expect(find.byKey(const Key('danmaku-style-panel')), findsNothing);
    expect(find.byIcon(Icons.palette_outlined), findsNothing);
    expect(find.byKey(const Key('player-danmaku-toggle')), findsOneWidget);
    expect(find.byKey(const Key('player-danmaku-settings')), findsOneWidget);
    expect(find.byKey(const Key('danmaku-input')), findsOneWidget);

    await tester.tap(find.byKey(const Key('player-danmaku-toggle')));
    expect(toggled, isTrue);
    await tester.tap(find.byKey(const Key('player-danmaku-settings')));
    expect(settingsOpened, isTrue);

    // The send slot still reveals for a non-empty draft; this does not submit
    // the comment, so no network request is made.
    await tester.enterText(find.byKey(const Key('danmaku-input')), '测试弹幕');
    await tester.pumpAndSettle();
    expect(find.text('发送'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'send capsule keeps a concentric pill and zero-clip fade/slide transition',
    (tester) async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = PlayerSession(service: BiliPlaybackService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      final settingsKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Center(
              child: AnchoredDanmakuBar(
                session: session,
                maxInputWidth: 300,
                allowInput: true,
                settingsOpen: false,
                settingsKey: settingsKey,
                onToggle: () {},
                onOpenSettings: () {},
                onInputFocusChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.byType(AnchoredDanmakuBar);
      final capsule = find.byKey(settingsKey);
      final toggle = find.byKey(const Key('player-danmaku-toggle'));
      final tune = find.byKey(const Key('player-danmaku-settings'));
      final input = find.byKey(const Key('danmaku-input'));
      final send = find.byKey(const Key('danmaku-send-button'));

      // Empty + unfocused: no send capsule, no BackdropFilter.
      expect(find.text('发送'), findsNothing);
      expect(
        find.descendant(of: bar, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      final compactBefore = tester.getRect(capsule);
      final toggleBefore = tester.getRect(toggle);
      final tuneBefore = tester.getRect(tune);
      final inputBefore = tester.getRect(input);

      // Focus-only empty state shows the soft, low-presence capsule.
      await tester.tap(input);
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull);
        if (send.evaluate().isNotEmpty) {
          final size = tester.getSize(send);
          expect(size.width, closeTo(44, 0.01));
          expect(size.height, closeTo(22, 0.01));
          expect(
            find.ancestor(of: send, matching: find.byType(ClipRect)),
            findsNothing,
          );
          for (final transform in tester.widgetList<Transform>(
            find.ancestor(of: send, matching: find.byType(Transform)),
          )) {
            expect(transform.transform.getMaxScaleOnAxis(), closeTo(1, 0.001));
          }
        }
      }
      await tester.pumpAndSettle();
      expect(send, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.byType(AnimatedScale)),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.byType(BackdropFilter)),
        findsNothing,
      );

      final outer = tester.getRect(capsule);
      final toggleRect = tester.getRect(toggle);
      final sendRect = tester.getRect(send);
      expect(outer, compactBefore);
      expect(toggleRect, toggleBefore);
      expect(sendRect.width, closeTo(44, 0.01));
      expect(sendRect.height, closeTo(toggleRect.height, 0.01));
      final leftInset = toggleRect.left - outer.left;
      final rightInset = outer.right - sendRect.right;
      final topInset = toggleRect.top - outer.top;
      final bottomInset = outer.bottom - toggleRect.bottom;
      expect(rightInset, closeTo(leftInset, 0.5));
      expect(sendRect.top - outer.top, closeTo(topInset, 0.5));
      expect(outer.bottom - sendRect.bottom, closeTo(bottomInset, 0.5));

      final outerDecoration =
          tester.widget<Container>(capsule).decoration! as BoxDecoration;
      expect(outerDecoration.borderRadius, BorderRadius.circular(16));
      final buttonDecoration =
          tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: send,
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration;
      expect(buttonDecoration.borderRadius, BorderRadius.circular(11));
      expect(16 - leftInset, closeTo(11, 0.5));

      final cs = Theme.of(tester.element(bar)).colorScheme;
      final softColor = buttonDecoration.color!;
      expect(softColor, isNot(cs.primary));
      expect(softColor.a, lessThan(1));

      // Focused empty -> typed text: smooth color highlight, no outer jitter.
      await tester.enterText(input, '测试弹幕');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      final highlightedDecoration =
          tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: send,
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration;
      expect(highlightedDecoration.color, cs.primary);
      final defaultTextStyle = tester.widget<AnimatedDefaultTextStyle>(
        find.descendant(
          of: send,
          matching: find.byType(AnimatedDefaultTextStyle),
        ),
      );
      expect(defaultTextStyle.style.color, cs.onPrimary);
      expect(defaultTextStyle.style.fontWeight, FontWeight.w600);
      expect(tester.getRect(capsule), outer);
      expect(tester.getRect(toggle), toggleRect);
      expect(tester.getRect(tune), tuneBefore);
      expect(tester.getSize(input).width, closeTo(inputBefore.width - 56, 0.5));

      // Clearing text while still focused returns to soft color, layout stable.
      await tester.enterText(input, '');
      await tester.pumpAndSettle();
      expect(send, findsOneWidget);
      expect(tester.getRect(capsule), outer);
      expect(tester.getRect(toggle), toggleRect);
      expect(tester.getRect(tune), tuneBefore);
      expect(tester.takeException(), isNull);

      // Unfocus fades the capsule out completely, then collapses the slot.
      FocusManager.instance.primaryFocus?.unfocus();
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull);
        if (send.evaluate().isNotEmpty) {
          final size = tester.getSize(send);
          expect(size.width, closeTo(44, 0.01));
          expect(size.height, closeTo(22, 0.01));
        }
      }
      await tester.pumpAndSettle();
      expect(find.text('发送'), findsNothing);
      expect(tester.getRect(capsule), outer);
      expect(tester.getRect(toggle), toggleRect);
      expect(tester.getRect(tune), tuneBefore);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sending keeps the send capsule geometry stable', (tester) async {
    final sent = <String>[];
    final gate = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Center(
            child: DanmakuInputBar(
              danmakuVisible: true,
              allowInput: true,
              inputWidth: 300,
              inputFieldKey: const Key('direct-danmaku-input'),
              hintText: '发个友善的弹幕...',
              onToggle: () {},
              onOpenSettings: () {},
              onSend: (text) {
                sent.add(text);
                return gate.future;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('direct-danmaku-input'));
    final send = find.byKey(const Key('danmaku-send-button'));
    await tester.enterText(input, '  hello  ');
    await tester.pumpAndSettle();
    final before = tester.getRect(send);

    await tester.tap(send);
    await tester.pump();
    expect(sent, ['hello']);
    expect(find.byType(PiliLoader), findsOneWidget);
    expect(tester.getRect(send), before);
    expect(tester.takeException(), isNull);

    gate.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('发送'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
