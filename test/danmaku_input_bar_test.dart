import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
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
}
