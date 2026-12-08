import 'package:bilipure/app.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/providers/home_channel_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';
import 'support/fake_home_service.dart';

void main() {
  testWidgets('Ctrl K focuses global search and Ctrl Shift K opens commands', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(),
          ),
          homeServiceProvider.overrideWith((ref) async => FakeHomeService()),
        ],
        child: const BiliPureApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const Key('global-search')),
    );
    expect(field.focusNode!.hasFocus, isTrue);
    expect(find.byKey(const Key('global-search-overlay')), findsOneWidget);
    expect(find.byKey(const Key('command-palette-input')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('global-search-overlay')), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('command-palette-input')), findsOneWidget);
    final input = tester.widget<TextField>(
      find.byKey(const Key('command-palette-input')),
    );
    expect(input.textAlignVertical, TextAlignVertical.center);
    expect(input.maxLines, 1);
    expect(input.decoration, isNull);
    expect(input.style?.fontSize, 13.5);
    expect(find.text('切换画质增强：Anime4K'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('command-palette-input')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('command palette sniffs a clipboard BV link', (tester) async {
    tester.view.physicalSize = const Size(1120, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'https://www.bilibili.com/video/BV1GJ411x7h7'};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(),
          ),
          homeServiceProvider.overrideWith((ref) async => FakeHomeService()),
        ],
        child: const BiliPureApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('clipboard-sniffer-banner')), findsOneWidget);
    expect(find.textContaining('检测到剪贴板视频链接'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('clipboard-sniffer-banner')), findsNothing);
  });
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}
