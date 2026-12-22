import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/widgets/live_emote_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _inlineItem = LiveEmoteItem(
  id: 1,
  emoji: '[赞]',
  descript: '[赞]',
  emoticonUnique: 'emoji_1',
  url: 'https://i0.hdslb.com/bfs/live/emoji.png',
  width: 20,
  height: 20,
  perm: 1,
  unlockNeedGift: 0,
  unlockNeedLevel: 0,
  unlockShowText: '',
  identity: 0,
  isDynamic: false,
  bulgeDisplay: 0,
  inPlayerArea: 1,
  valueType: 0,
);

const _lockedItem = LiveEmoteItem(
  id: 2,
  emoji: '桀桀桀',
  descript: '桀桀桀',
  emoticonUnique: 'room_123_1',
  url: 'https://i0.hdslb.com/bfs/live/locked.png',
  width: 162,
  height: 162,
  perm: 0,
  unlockNeedGift: 31164,
  unlockNeedLevel: 1,
  unlockShowText: '粉丝团',
  identity: 1,
  isDynamic: true,
  bulgeDisplay: 1,
  inPlayerArea: 1,
  valueType: 0,
  isRoomExclusive: true,
);

const _stickerItem = LiveEmoteItem(
  id: 3,
  emoji: '好耶',
  descript: '好耶',
  emoticonUnique: 'room_123_2',
  url: 'https://i0.hdslb.com/bfs/live/room.png',
  width: 162,
  height: 162,
  perm: 1,
  unlockNeedGift: 0,
  unlockNeedLevel: 0,
  unlockShowText: '',
  identity: 0,
  isDynamic: true,
  bulgeDisplay: 0,
  inPlayerArea: 1,
  valueType: 0,
  isRoomExclusive: true,
);

const _packages = [
  LiveEmotePackage(
    id: 1,
    name: '通用表情',
    type: 1,
    coverUrl: 'https://i0.hdslb.com/bfs/live/common.png',
    emotes: [_inlineItem],
    perm: 1,
    description: '',
    isRoomExclusive: false,
  ),
  LiveEmotePackage(
    id: 7,
    name: '房间专属表情',
    type: 2,
    coverUrl: 'https://i0.hdslb.com/bfs/live/room_cover.png',
    emotes: [_lockedItem, _stickerItem],
    perm: 1,
    description: '',
    isRoomExclusive: true,
  ),
];

void main() {
  testWidgets('live emote panel switches tabs, inserts inline and sends sticker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final catalog = ValueNotifier<LiveEmoteCatalog>(
      const LiveEmoteCatalog(packages: _packages),
    );
    addTearDown(catalog.dispose);
    final inlineEvents = <LiveEmoteItem>[];
    final stickerEvents = <LiveEmoteItem>[];
    var closeCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: LiveEmotePanel(
                  catalogListenable: catalog,
                  anchorRect: const Rect.fromLTWH(700, 680, 200, 34),
                  onInlineEmoji: inlineEvents.add,
                  onSticker: stickerEvents.add,
                  onClose: () => closeCount++,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('live-emote-tab-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-emote-tab-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-emote-item-emoji_1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-emote-item-emoji_1')));
    await tester.pump();
    expect(inlineEvents, [_inlineItem]);
    expect(stickerEvents, isEmpty);
    expect(closeCount, 1);

    await tester.tap(find.byKey(const ValueKey('live-emote-tab-7')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('live-emote-item-room_123_1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('live-emote-item-room_123_2')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-emote-item-room_123_1')));
    await tester.pump();
    expect(stickerEvents, isEmpty);
    expect(find.textContaining('需粉丝团解锁'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-emote-item-room_123_2')));
    await tester.pump();
    expect(stickerEvents, [_stickerItem]);
    expect(closeCount, 2);
  });

  testWidgets('live emote button uses 15 -> 10 radius hover without InkWell', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Center(
            child: LiveEmoteButton(active: false, onTap: () {}),
          ),
        ),
      ),
    );
    AnimatedContainer container() => tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(LiveEmoteButton),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (container().decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(15),
    );
    expect(
      find.descendant(
        of: find.byType(LiveEmoteButton),
        matching: find.byType(InkWell),
      ),
      findsNothing,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byType(LiveEmoteButton)));
    addTearDown(mouse.removePointer);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      (container().decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(10),
    );
  });
}
