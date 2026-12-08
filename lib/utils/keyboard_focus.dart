import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether the primary focus currently belongs to an editable text field.
///
/// The primary focus node is attached by a [Focus] widget that lives *inside*
/// [EditableText], so checking `primaryFocus.context.widget is TextField` is
/// never true. Walk from the focused context instead.
bool isEditableTextFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  if (context.widget is EditableText) return true;
  return context.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Whether the player page owning [context] is the top-most route.
///
/// A page covered by a settings dialog, confirm sheet or another pushed route
/// must leave the event alone so the route on top can handle it.
bool isPlayerRouteCurrent(BuildContext context) =>
    ModalRoute.of(context)?.isCurrent == true;

/// Whether keyboard focus belongs to a layer outside the route owning
/// [context], such as a cursor context menu inserted into the root overlay.
///
/// Focus inside the page, its sidebar or any of its text fields resolves to
/// the same [ModalRoute], so normal shortcuts keep working. Overlay menus are
/// inserted above the navigator and have no [ModalRoute] ancestor; keys belong
/// to the menu while it is open.
///
/// Unfocusing the route's own scope moves the primary focus to an ancestor
/// scope above the navigator (also outside any [ModalRoute]). That focus is
/// still an ancestor of [context] and must not block the player.
bool isKeyboardFocusOutsideRoute(BuildContext context) {
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) return false;
  if (identical(ModalRoute.of(focusContext), ModalRoute.of(context))) {
    return false;
  }
  var focusIsAncestor = false;
  context.visitAncestorElements((element) {
    if (identical(element, focusContext)) {
      focusIsAncestor = true;
      return false;
    }
    return true;
  });
  return !focusIsAncestor;
}

/// Gives Escape back to the player while a text field owns focus: blur the
/// field so the next key controls playback again. Returns true when the event
/// was consumed.
///
/// While an IME composition is active Escape belongs to the candidate window,
/// so it is left for the editor instead of dropping the input focus.
bool releaseTextInputOnEscape(KeyEvent event) {
  if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
    return false;
  }
  if (isEditableTextComposing()) return false;
  FocusManager.instance.primaryFocus?.unfocus();
  return true;
}

/// Whether the focused text field is currently inside an IME composition.
///
/// While composing, Enter/arrows/backspace belong to the candidate window and
/// must not be consumed by app shortcuts.
bool isEditableTextComposing() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final editable = context.widget is EditableText
      ? context.widget as EditableText
      : context.findAncestorWidgetOfExactType<EditableText>();
  final composing = editable?.controller.value.composing;
  return composing != null && composing.isValid && !composing.isCollapsed;
}

/// A [ShortcutActivator] that refuses to match while an editable text field is
/// focused, letting the key reach the editor and its IME instead of being
/// swallowed by [CallbackShortcuts].
class EditableGatedActivator extends ShortcutActivator {
  const EditableGatedActivator(this.inner);

  final ShortcutActivator inner;

  @override
  Iterable<LogicalKeyboardKey>? get triggers => inner.triggers;

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      !isEditableTextFocused() && inner.accepts(event, state);

  @override
  String debugDescribeKeys() => inner.debugDescribeKeys();
}
