import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_text_context_menu.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/widgets/bili_text_field.dart';
import 'package:bilipure/ui/widgets/comment_message.dart';
import 'package:bilipure/ui/widgets/comment_tile.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

void main() {
  testWidgets(
    'BiliTextField right-click M3E menu copies and pastes text',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var clipboardText = '粘贴测试内容';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboardText = (call.arguments as Map)['text'] as String? ?? '';
          } else if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': clipboardText};
          } else if (call.method == 'Clipboard.hasStrings') {
            return <String, dynamic>{'value': clipboardText.isNotEmpty};
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final controller = TextEditingController(text: '你好 Kirami');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: BiliTextField(
              fieldKey: const Key('test-field'),
              controller: controller,
              hintText: '输入',
            ),
          ),
        ),
      ),
    );

    final fieldFinder = find.byKey(const Key('test-field'));
    await tester.tap(fieldFinder);
    await tester.pump();

    // Right-click inside the text field with a mouse to open the M3E menu.
    final center = tester.getCenter(fieldFinder);
    final secondaryMouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await secondaryMouse.addPointer(location: center);
    addTearDown(secondaryMouse.removePointer);

    Future<void> rightClick() async {
      await secondaryMouse.down(center);
      await secondaryMouse.up();
      await tester.pumpAndSettle();
    }

    await rightClick();
    expect(find.byKey(const Key('pili-text-context-menu')), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);
    expect(find.text('粘贴'), findsOneWidget);

    // Click '全选' -> must select all text cleanly.
    await tester.tap(find.byKey(const Key('pili-text-menu-selectAll')));
    await tester.pumpAndSettle();
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 9),
    );

    // Right-click again -> click '复制' -> clipboard updated!
    await rightClick();
    await tester.tap(find.byKey(const Key('pili-text-menu-copy')));
    await tester.pumpAndSettle();
    expect(clipboardText, '你好 Kirami');

    // All text is still selected, so right-clicking and clicking '粘贴' replaces it!
    clipboardText = '替换后的文本';
    await rightClick();
    await tester.tap(find.byKey(const Key('pili-text-menu-paste')));
    await tester.pumpAndSettle();
      expect(controller.text, '替换后的文本');
    },
  );

  testWidgets(
    'CommentMessage uses M3E context menu and copies selection',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var clipboardText = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboardText = (call.arguments as Map)['text'] as String? ?? '';
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(24),
            child: CommentMessage(message: '橘长橘长可复制测试', emotes: []),
          ),
        ),
      ),
    );

    final textFinder = find.byType(SelectionArea);
    final center = tester.getCenter(textFinder);
    final box = tester.getRect(textFinder);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset(box.left + 2, center.dy));
    addTearDown(mouse.removePointer);

    await mouse.down(Offset(box.left + 2, center.dy));
    await mouse.moveTo(Offset(box.left + 90, center.dy));
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();

    final target = Offset(box.left + 30, center.dy);
    final secondaryMouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await secondaryMouse.addPointer(location: target);
    addTearDown(secondaryMouse.removePointer);
    await secondaryMouse.down(target);
    await secondaryMouse.up();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pili-text-context-menu')), findsOneWidget);
    expect(find.byKey(const Key('pili-text-menu-copy')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pili-text-menu-copy')));
    await tester.pumpAndSettle();
    expect(clipboardText, isNotEmpty);
  });

  testWidgets(
    'SelectionArea copies selection on mouse left-click of M3E menu copy item',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var clipboardText = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String? ?? '';
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(48),
              child: SelectionArea(
                contextMenuBuilder: buildPiliSelectableContextMenu,
                child: const Text('Kirami 播放器简介可复制文本测试'),
              ),
            ),
          ),
        ),
      );

      final textFinder = find.text('Kirami 播放器简介可复制文本测试');
      final box = tester.getRect(textFinder);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(box.left + 2, box.center.dy));
      addTearDown(mouse.removePointer);

      await mouse.down(Offset(box.left + 2, box.center.dy));
      await mouse.moveTo(Offset(box.left + 120, box.center.dy));
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();

      final target = Offset(box.left + 40, box.center.dy);
      final secondaryMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await secondaryMouse.addPointer(location: target);
      addTearDown(secondaryMouse.removePointer);
      await secondaryMouse.down(target);
      await secondaryMouse.up();
      await secondaryMouse.removePointer();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pili-text-context-menu')), findsOneWidget);
      final copyFinder = find.byKey(const Key('pili-text-menu-copy'));
      expect(copyFinder, findsOneWidget);
      final copyCenter = tester.getCenter(copyFinder);

      final primaryMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await primaryMouse.addPointer(location: copyCenter);
      addTearDown(primaryMouse.removePointer);
      await primaryMouse.down(copyCenter);
      await tester.pump();
      await primaryMouse.up();
      await primaryMouse.removePointer();
      await tester.pumpAndSettle();

      expect(clipboardText, isNotEmpty);
    },
  );

  testWidgets(
    'CommentTile with onSeek preserves selection and copies when moving mouse to M3E menu',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var clipboardText = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String? ?? '';
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final comment = CommentItem(
        rpid: 1,
        root: 1,
        parent: 0,
        mid: 2,
        uname: '希希芙',
        avatarUrl: '',
        message: '橘长橘长可复制测试内容',
        emotes: const [],
        pictures: const [],
        likeCount: 1,
        replyCount: 0,
        createdAt: DateTime(2026, 12, 7),
        previewReplies: const [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentServiceProvider.overrideWith((_) async => FakeContentService()),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(24),
                child: CommentTile(
                  comment: comment,
                  aid: 100,
                  onSeek: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      final textFinder = find.byType(SelectionArea);
      final box = tester.getRect(textFinder);
      final dragStart = Offset(box.left + 2, box.center.dy);
      final dragEnd = Offset(box.left + 110, box.center.dy);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: dragStart);
      addTearDown(mouse.removePointer);
      await mouse.down(dragStart);
      await mouse.moveTo(dragEnd);
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();

      // Right-click near bottom-left of selected text so the menu opens below
      // and moving onto the menu triggers CommentTile hover exit / rebuild.
      final target = Offset(box.left + 30, box.center.dy);
      final secondaryMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await secondaryMouse.addPointer(location: target);
      addTearDown(secondaryMouse.removePointer);
      await secondaryMouse.down(target);
      await secondaryMouse.up();
      await secondaryMouse.removePointer();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pili-text-context-menu')), findsOneWidget);
      final copyFinder = find.byKey(const Key('pili-text-menu-copy'));
      expect(copyFinder, findsOneWidget);
      final copyCenter = tester.getCenter(copyFinder);

      final primaryMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await primaryMouse.addPointer(location: target);
      addTearDown(primaryMouse.removePointer);
      await primaryMouse.moveTo(copyCenter);
      await tester.pumpAndSettle();
      await primaryMouse.down(copyCenter);
      await tester.pump();
      await primaryMouse.up();
      await primaryMouse.removePointer();
      await tester.pumpAndSettle();

      expect(clipboardText, isNotEmpty);
    },
  );

  testWidgets(
    'CommentMessage with onSeek keeps selection across parent rebuilds',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var clipboardText = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String? ?? '';
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final rebuildTick = ValueNotifier<int>(0);
      addTearDown(rebuildTick.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: ValueListenableBuilder<int>(
                valueListenable: rebuildTick,
                builder: (context, _, _) => CommentMessage(
                  message: '橘长橘长 00:12 可复制测试内容',
                  emotes: const [],
                  onSeek: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      final textFinder = find.byType(SelectionArea);
      final box = tester.getRect(textFinder);
      final dragStart = Offset(box.left + 2, box.center.dy);
      final dragEnd = Offset(box.left + 80, box.center.dy);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: dragStart);
      addTearDown(mouse.removePointer);
      await mouse.down(dragStart);
      await mouse.moveTo(dragEnd);
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();

      final target = Offset(box.left + 25, box.center.dy);
      final secondaryMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await secondaryMouse.addPointer(location: target);
      addTearDown(secondaryMouse.removePointer);
      await secondaryMouse.down(target);
      await secondaryMouse.up();
      await secondaryMouse.removePointer();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pili-text-context-menu')), findsOneWidget);
      expect(find.byKey(const Key('pili-text-menu-copy')), findsOneWidget);

      // Simulate parent rebuild (like CommentTile hover exit or player tick).
      rebuildTick.value++;
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pili-text-context-menu')), findsOneWidget);
      final copyFinder = find.byKey(const Key('pili-text-menu-copy'));
      expect(copyFinder, findsOneWidget);
      final copyCenter = tester.getCenter(copyFinder);

      final primaryMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await primaryMouse.addPointer(location: copyCenter);
      addTearDown(primaryMouse.removePointer);
      await primaryMouse.down(copyCenter);
      await tester.pump();
      await primaryMouse.up();
      await primaryMouse.removePointer();
      await tester.pumpAndSettle();

      expect(clipboardText, isNotEmpty);
    },
  );
}
