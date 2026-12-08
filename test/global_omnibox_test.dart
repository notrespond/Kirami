import 'dart:io';

import 'package:bilipure/core/content/bili_search_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/search/search_direct.dart';
import 'package:bilipure/core/search/search_history_store.dart';
import 'package:bilipure/models/global_search.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:bilipure/providers/global_search_provider.dart';
import 'package:bilipure/providers/search_providers.dart';
import 'package:bilipure/ui/widgets/global_omnibox.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SuggestionService extends BiliSearchService {
  _SuggestionService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  @override
  Future<List<SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async => const [
    SearchSuggestion(term: '动画', label: '<em>动画</em>'),
    SearchSuggestion(term: '动画电影', label: '动画电影'),
  ];
}

class _Result {
  String? search;
  SearchDirectTarget? direct;
  String? vod;
  SearchScope? scope;
}

Future<Directory> _tempStore() async {
  final directory = Directory.systemTemp.createTempSync('omnibox-test-');
  addTearDown(() {
    try {
      directory.deleteSync(recursive: true);
    } catch (_) {}
  });
  return directory;
}

Widget _app({required Directory directory, required _Result result}) {
  return ProviderScope(
    overrides: [
      searchServiceProvider.overrideWith((ref) async => _SuggestionService()),
      searchHistoryStoreProvider.overrideWithValue(
        SearchHistoryStore(directory: directory),
      ),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SizedBox(
              width: 700,
              child: Align(
                alignment: Alignment.topCenter,
                child: GlobalOmnibox(
                  compact: false,
                  onSearch: (value) => result.search = value,
                  onDirect: (value) => result.direct = value,
                  onVodSearch: (value) => result.vod = value,
                  onScopeChanged: (value) => result.scope = value,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'focus expands the frame and shows recent history at 100% width',
    (tester) async {
      final directory = await _tempStore();
      final result = _Result();
      await tester.pumpWidget(_app(directory: directory, result: result));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(GlobalOmnibox)),
      );
      container.read(globalSearchProvider.notifier).history.value = const [
        '动画',
        '葬送的芙莉莲',
      ];
      final shellBefore = tester.getSize(
        find.byKey(const Key('omnibox-shell')),
      );
      final fieldBefore = tester
          .getSize(find.byKey(const Key('global-search')))
          .width;
      final before = tester.getSize(find.byKey(const Key('search-frame')));
      await tester.tap(find.byKey(const Key('global-search')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 250));
      final shellAfter = tester.getSize(
        find.byKey(const Key('omnibox-shell')),
      );
      expect(shellAfter.width, shellBefore.width);
      expect(
        tester.getSize(find.byKey(const Key('global-search'))).width,
        fieldBefore,
      );
      final after = tester.getSize(find.byKey(const Key('search-frame')));
      expect(after.width, greaterThan(before.width + 20));
      final overlay = find.byKey(const Key('global-search-overlay'));
      expect(overlay, findsOneWidget);
      final overlayDecoration =
          tester.widget<Container>(overlay).decoration! as BoxDecoration;
      expect(overlayDecoration.boxShadow, isNull);
      expect(
        find.descendant(of: overlay, matching: find.byType(AnimatedSize)),
        findsNothing,
      );
      expect(
        tester.getSize(find.byKey(const Key('omnibox-suffix'))),
        const Size(48, 24),
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('omnibox-clear-layer')),
            )
            .opacity,
        0,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('omnibox-ctrl-k-layer')),
            )
            .opacity,
        0,
      );
      expect(find.text('最近搜索'), findsOneWidget);
      expect(find.text('动画'), findsWidgets);
      expect(
        tester.getSize(overlay).width,
        closeTo(tester.getSize(find.byKey(const Key('omnibox-shell'))).width, 0.6),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(overlay, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('suggestions support keyboard selection and submit', (
    tester,
  ) async {
    final directory = await _tempStore();
    final result = _Result();
    await tester.pumpWidget(_app(directory: directory, result: result));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('global-search')), '动');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('omnibox-clear-layer')),
          )
          .opacity,
      1,
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('omnibox-ctrl-k-layer')),
          )
          .opacity,
      0,
    );
    expect(find.byKey(const ValueKey('omnibox-suggestion-0')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(result.search, '动画');
    expect(result.direct, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pressing enter submits typed text instead of first suggestion', (
    tester,
  ) async {
    final directory = await _tempStore();
    final result = _Result();
    await tester.pumpWidget(_app(directory: directory, result: result));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('global-search')), '自定义词');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byKey(const ValueKey('omnibox-suggestion-0')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(result.search, '自定义词');
    expect(result.direct, isNull);

    // Selecting row 0 with Down then returning with Up restores typed text.
    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('global-search')), '动');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(result.search, '动');
    expect(tester.takeException(), isNull);
  });

  testWidgets('direct targets win over suggestions', (tester) async {
    final directory = await _tempStore();
    final result = _Result();
    await tester.pumpWidget(_app(directory: directory, result: result));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('global-search')),
      'BV1GJ411x7h8',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const Key('omnibox-direct')), findsOneWidget);
    await tester.tap(find.byKey(const Key('omnibox-direct')));
    await tester.pump();
    expect(result.direct?.kind, SearchDirectKind.video);
    expect(result.direct?.value, 'BV1GJ411x7h8');
  });

  testWidgets('VOD entry and scope menu callbacks fire', (tester) async {
    final directory = await _tempStore();
    final result = _Result();
    await tester.pumpWidget(_app(directory: directory, result: result));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('global-search')), '进击的巨人');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.byKey(const Key('omnibox-vod-entry')));
    await tester.pump();
    expect(result.vod, '进击的巨人');

    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('omnibox-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('影视'));
    await tester.pumpAndSettle();
    expect(result.scope, SearchScope.ft);
    expect(find.text('影视'), findsOneWidget);
  });

  testWidgets('placeholder and input stay vertically centered without losing focus', (
    tester,
  ) async {
    final directory = await _tempStore();
    final result = _Result();
    await tester.pumpWidget(_app(directory: directory, result: result));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const Key('global-search')),
    );
    expect(field.decoration, isNull);

    final shellRect = tester.getRect(find.byKey(const Key('omnibox-shell')));
    final hintRect = tester.getRect(
      find.byKey(const Key('global-search-hint')),
    );
    final editableRect = tester.getRect(find.byType(EditableText));

    expect(
      (hintRect.center.dy - shellRect.center.dy).abs(),
      lessThanOrEqualTo(1.0),
    );
    expect(
      (editableRect.center.dy - shellRect.center.dy).abs(),
      lessThanOrEqualTo(1.0),
    );
    expect(
      (hintRect.center.dy - editableRect.center.dy).abs(),
      lessThanOrEqualTo(0.5),
    );

    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('global-search')), '中文搜索');
    await tester.pump();

    expect(field.focusNode?.hasFocus, isTrue);
    expect(find.byKey(const Key('global-search-hint')), findsNothing);
    expect(
      (tester.getRect(find.byType(EditableText)).center.dy -
              shellRect.center.dy)
          .abs(),
      lessThanOrEqualTo(1.0),
    );
  });

  testWidgets('arrow keys cycle suggestions without moving text caret', (
    tester,
  ) async {
    final directory = await _tempStore();
    final result = _Result();
    await tester.pumpWidget(_app(directory: directory, result: result));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('global-search')), '动画');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final controller = tester
        .widget<TextField>(find.byKey(const Key('global-search')))
        .controller!;
    expect(controller.selection, const TextSelection.collapsed(offset: 2));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.selection, const TextSelection.collapsed(offset: 2));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.selection, const TextSelection.collapsed(offset: 2));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(controller.selection, const TextSelection.collapsed(offset: 2));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(result.search, '动画电影');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'right-click M3E paste item works inside focused omnibox without dismissing overlay on pointer down',
    (tester) async {
      var clipboardText = 'BV1xx411c7mD';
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

      final directory = await _tempStore();
      final result = _Result();
      await tester.pumpWidget(_app(directory: directory, result: result));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(GlobalOmnibox)),
      );
      container.read(globalSearchProvider.notifier).history.value = const [
        '最近搜索记录',
      ];

      final fieldFinder = find.byKey(const Key('global-search'));
      await tester.tap(fieldFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('global-search-overlay')), findsOneWidget);

      // Secondary click opens the M3E context menu over the open overlay.
      final target = tester.getCenter(fieldFinder);
      final secondary = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await secondary.addPointer(location: target);
      addTearDown(secondary.removePointer);
      await secondary.down(target);
      await secondary.up();
      await secondary.removePointer();
      await tester.pumpAndSettle();

      final pasteItem = find.byKey(const Key('pili-text-menu-paste'));
      expect(pasteItem, findsOneWidget);

      // Real mouse click: pointer down must NOT dismiss the menu via TapRegion.onTapOutside.
      final pasteCenter = tester.getCenter(pasteItem);
      final primary = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await primary.addPointer(location: pasteCenter);
      addTearDown(primary.removePointer);
      await primary.down(pasteCenter);
      await tester.pump();
      expect(pasteItem, findsOneWidget);
      await primary.up();
      await primary.removePointer();
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(fieldFinder);
      expect(field.controller?.text, 'BV1xx411c7mD');
      expect(field.focusNode?.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
