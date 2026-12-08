import 'package:bilipure/utils/keyboard_focus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('detects editable focus and IME composition', (tester) async {
    final controller = TextEditingController();
    final fieldFocus = FocusNode();
    final buttonFocus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(fieldFocus.dispose);
    addTearDown(buttonFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(controller: controller, focusNode: fieldFocus),
              Focus(
                focusNode: buttonFocus,
                child: const SizedBox(width: 40, height: 40),
              ),
            ],
          ),
        ),
      ),
    );

    expect(isEditableTextFocused(), isFalse);

    fieldFocus.requestFocus();
    await tester.pump();
    expect(isEditableTextFocused(), isTrue);
    expect(isEditableTextComposing(), isFalse);

    controller.value = const TextEditingValue(
      text: 'dong',
      selection: TextSelection.collapsed(offset: 4),
      composing: TextRange(start: 0, end: 4),
    );
    await tester.pump();
    expect(isEditableTextComposing(), isTrue);

    controller.value = const TextEditingValue(
      text: '动画',
      selection: TextSelection.collapsed(offset: 2),
    );
    await tester.pump();
    expect(isEditableTextComposing(), isFalse);

    buttonFocus.requestFocus();
    await tester.pump();
    expect(isEditableTextFocused(), isFalse);
  });

  testWidgets('gated activator lets keys reach a focused text field', (
    tester,
  ) async {
    final controller = TextEditingController();
    final fieldFocus = FocusNode();
    final stageFocus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(fieldFocus.dispose);
    addTearDown(stageFocus.dispose);
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: {
              const EditableGatedActivator(
                SingleActivator(LogicalKeyboardKey.space),
              ): () =>
                  presses++,
            },
            child: Column(
              children: [
                TextField(controller: controller, focusNode: fieldFocus),
                Focus(
                  focusNode: stageFocus,
                  child: const SizedBox(width: 40, height: 40),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    fieldFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(
      presses,
      0,
      reason: 'space must reach the editor while it owns the focus',
    );

    stageFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(presses, 1);
  });

  testWidgets('player guards ignore keys owned by other routes and overlays', (
    tester,
  ) async {
    final pageFocus = FocusNode(debugLabel: 'Page');
    final menuFocus = FocusNode(debugLabel: 'Context menu');
    addTearDown(pageFocus.dispose);
    addTearDown(menuFocus.dispose);
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              pageContext = context;
              return Focus(
                focusNode: pageFocus,
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
      ),
    );

    pageFocus.requestFocus();
    await tester.pump();
    expect(isPlayerRouteCurrent(pageContext), isTrue);
    expect(isKeyboardFocusOutsideRoute(pageContext), isFalse);

    // Cursor menus are inserted into the root overlay: they are focusable but
    // have no ModalRoute ancestor, so the player must leave their keys alone.
    final overlay = Overlay.of(pageContext, rootOverlay: true);
    final entry = OverlayEntry(
      builder: (_) => Focus(
        autofocus: true,
        focusNode: menuFocus,
        child: const SizedBox.shrink(),
      ),
    );
    overlay.insert(entry);
    await tester.pump();
    // A cursor menu explicitly claims focus; `autofocus` alone loses to the
    // already-focused route scope.
    menuFocus.requestFocus();
    await tester.pump();
    expect(menuFocus.hasFocus, isTrue);
    expect(isKeyboardFocusOutsideRoute(pageContext), isTrue);

    entry.remove();
    await tester.pump();
    expect(isKeyboardFocusOutsideRoute(pageContext), isFalse);

    // Unfocusing the route's own scope moves focus to an ancestor scope above
    // the navigator; that focus must still count as the player's, not as an
    // overlay menu, otherwise every shortcut dies after tapping the canvas.
    FocusScope.of(pageContext).requestFocus();
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context,
      isNotNull,
      reason: 'the ancestor-scope branch must actually be exercised',
    );
    expect(isKeyboardFocusOutsideRoute(pageContext), isFalse);

    // A pushed dialog makes the player route non-current so the dialog owns
    // Escape, arrows and Space.
    final dialog = showDialog<void>(
      context: pageContext,
      builder: (_) => const AlertDialog(title: Text('dialog')),
    );
    await tester.pumpAndSettle();
    expect(isPlayerRouteCurrent(pageContext), isFalse);
    Navigator.of(pageContext, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    await dialog;
    expect(isPlayerRouteCurrent(pageContext), isTrue);
  });

  testWidgets(
    'escape releases a focused text field unless the IME is composing',
    (tester) async {
      final controller = TextEditingController();
      final fieldFocus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(fieldFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextField(controller: controller, focusNode: fieldFocus),
          ),
        ),
      );
      const escapeDown = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.escape,
        logicalKey: LogicalKeyboardKey.escape,
        timeStamp: Duration.zero,
      );

      fieldFocus.requestFocus();
      await tester.pump();
      expect(releaseTextInputOnEscape(escapeDown), isTrue);
      await tester.pump();
      expect(isEditableTextFocused(), isFalse);

      fieldFocus.requestFocus();
      controller.value = const TextEditingValue(
        text: 'dong',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      );
      await tester.pump();
      expect(releaseTextInputOnEscape(escapeDown), isFalse);
      expect(isEditableTextFocused(), isTrue);
    },
  );
}
