import 'package:bilipure/ui/widgets/bili_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({
  TextEditingController? controller,
  FocusNode? focusNode,
  ValueChanged<String>? onSubmitted,
  ValueChanged<String>? onChanged,
  Widget? prefix,
  Widget? suffix,
  bool showBorder = true,
  bool enabled = true,
  String hint = '请输入内容',
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 320,
        child: BiliTextField(
          fieldKey: const Key('bili-input'),
          hintKey: const Key('bili-hint'),
          controller: controller,
          focusNode: focusNode,
          hintText: hint,
          height: 34,
          fontSize: 12.5,
          prefix: prefix,
          suffix: suffix,
          showBorder: showBorder,
          enabled: enabled,
          onSubmitted: onSubmitted,
          onChanged: onChanged,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('editor opts out of InputDecorator entirely', (tester) async {
    await tester.pumpWidget(_host(prefix: const Icon(Icons.search, size: 16)));
    final field = tester.widget<TextField>(find.byKey(const Key('bili-input')));
    expect(field.maxLines, 1);
    expect(field.style?.fontSize, 12.5);
    expect(field.style?.height, 1.2);
    expect(field.style?.leadingDistribution, TextLeadingDistribution.even);
    expect(field.strutStyle?.forceStrutHeight, isTrue);
    expect(field.strutStyle?.leading, 0);
    expect(field.cursorHeight, closeTo(14.375, 0.01));
    // The regression this locks in: any decoration (even `collapsed`) makes
    // Flutter insert an InputDecorator, which pushes CJK ink ~3.5px down.
    expect(field.decoration, isNull);
    expect(
      find.descendant(
        of: find.byType(BiliTextField),
        matching: find.byType(InputDecorator),
      ),
      findsNothing,
    );
  });

  testWidgets('outer container owns height, fill and border', (tester) async {
    await tester.pumpWidget(
      _host(suffix: const SizedBox(width: 20, height: 20), showBorder: false),
    );
    final container = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(BiliTextField),
        matching: find.byType(AnimatedContainer),
      ),
    );
    final decoration = container.decoration as BoxDecoration;
    expect(decoration.border, isNull);
    expect(decoration.borderRadius, const BorderRadius.all(Radius.circular(8)));
    expect(tester.getSize(find.byType(BiliTextField)).height, 34);

    await tester.pumpWidget(_host(showBorder: true));
    final bordered = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(BiliTextField),
        matching: find.byType(AnimatedContainer),
      ),
    );
    final border = (bordered.decoration as BoxDecoration).border;
    expect(border, isA<Border>());
    expect((border! as Border).top.strokeAlign, BorderSide.strokeAlignInside);
  });

  testWidgets('placeholder and editor share one centred line', (tester) async {
    await tester.pumpWidget(_host());
    await tester.pump(const Duration(milliseconds: 220));
    final box = tester.getRect(find.byType(BiliTextField));
    final hint = tester.getRect(find.byKey(const Key('bili-hint')));
    final editor = tester.getRect(find.byKey(const Key('bili-input')));

    expect(box.height, 34);
    // Hint is painted by the widget itself, with the same style as the editor.
    expect(hint.center.dy, closeTo(editor.center.dy, 0.01));
    // Both sit on the true vertical centre of the box (pixel sampling in the
    // render tests measured -0.5px at worst).
    expect(editor.center.dy, closeTo(box.center.dy, 0.6));
    expect(editor.top, greaterThan(box.top));
    expect(editor.bottom, lessThan(box.bottom));
  });

  testWidgets('all compact heights keep the editor on the centre line', (
    tester,
  ) async {
    for (final height in [30.0, 32.0, 34.0, 36.0, 44.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: BiliTextField(
                  fieldKey: const Key('height-input'),
                  hintText: '高度 $height',
                  height: height,
                  fontSize: 12.5,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      final box = tester.getRect(find.byType(BiliTextField));
      final editor = tester.getRect(find.byKey(const Key('height-input')));
      expect(box.height, height, reason: 'height $height');
      expect(
        editor.center.dy,
        closeTo(box.center.dy, 0.6),
        reason: 'centre for height $height',
      );
      expect(editor.top, greaterThan(box.top), reason: 'no top gap leak');
      expect(editor.bottom, lessThan(box.bottom), reason: 'no bottom sink');
    }
  });

  testWidgets('first keystroke keeps the editor state and focus', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(_host(controller: controller, focusNode: focus));
    await tester.tap(find.byKey(const Key('bili-input')));
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    final editorBefore = tester.state<EditableTextState>(
      find.byType(EditableText),
    );
    await tester.enterText(find.byKey(const Key('bili-input')), 'b');
    await tester.pump();

    // The hint is painted as a sibling. Hiding it must not change the widget
    // tree above the editor, or the EditableText element (and its IME
    // connection and focus attachment) is recreated after the first character.
    expect(focus.hasFocus, isTrue);
    expect(
      identical(
        editorBefore,
        tester.state<EditableTextState>(find.byType(EditableText)),
      ),
      isTrue,
    );
    expect(controller.text, 'b');
  });

  testWidgets('placeholder hides as soon as text is entered', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller: controller));
    expect(find.byKey(const Key('bili-hint')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('bili-input')), '你好');
    await tester.pump();
    expect(controller.text, '你好');
    expect(find.byKey(const Key('bili-hint')), findsNothing);

    await tester.enterText(find.byKey(const Key('bili-input')), '');
    await tester.pump();
    expect(find.byKey(const Key('bili-hint')), findsOneWidget);
  });

  testWidgets('tapping the padding focuses the editor', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(_host(focusNode: focus));
    final box = tester.getRect(find.byType(BiliTextField));
    // 3px inside the top edge: outside the single-line editor, inside the box.
    await tester.tapAt(Offset(box.left + 40, box.top + 3));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('forwards controller, focus, change and submit callbacks', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    String? submitted;
    String? changed;
    await tester.pumpWidget(
      _host(
        controller: controller,
        focusNode: focus,
        onChanged: (value) => changed = value,
        onSubmitted: (value) => submitted = value,
      ),
    );
    await tester.tap(find.byKey(const Key('bili-input')));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.enterText(find.byKey(const Key('bili-input')), '测试文本');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(changed, '测试文本');
    expect(submitted, '测试文本');
    expect(controller.text, '测试文本');
  });

  testWidgets('disabled field keeps layout height and ignores input', (
    tester,
  ) async {
    final controller = TextEditingController(text: '只读内容');
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller: controller, enabled: false));
    expect(tester.getSize(find.byType(BiliTextField)).height, 34);
    final field = tester.widget<TextField>(find.byKey(const Key('bili-input')));
    expect(field.enabled, isFalse);
    expect(find.byKey(const Key('bili-hint')), findsNothing);
  });
}
