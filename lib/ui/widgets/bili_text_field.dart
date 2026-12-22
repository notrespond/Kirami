import 'package:flutter/material.dart';

import '../../core/widgets/pili_text_context_menu.dart';

/// Single-line input used across the app.
///
/// The visual box lives on the outer [AnimatedContainer]; the inner [TextField]
/// passes `decoration: null`, so Flutter inserts **no** [InputDecorator] at all.
///
/// Why that matters: `InputDecoration.collapsed` still goes through
/// `InputDecorator`, which reserves hint/label space and pushes the editable
/// down. Measured on Windows at DPR 1 with an identical style, CJK glyph ink
/// landed **3.5px below** the box centre through `collapsed`, while
/// `decoration: null` landed within 0.5px. No combination of `height`,
/// `leadingDistribution` or `StrutStyle` moves the `collapsed` case, because
/// those only resize the editable box that `InputDecorator` has already
/// offset. Dropping the decoration removes the offset at its source.
///
/// The placeholder is therefore painted by this widget as a plain [Text] that
/// sits in the same centred row as the editor, which gives it identical
/// metrics to typed text.
class BiliTextField extends StatefulWidget {
  const BiliTextField({
    super.key,
    this.controller,
    this.focusNode,
    required this.hintText,
    this.height = 34,
    this.fontSize = 12.5,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.focusedBorderRadius,
    this.fillColor,
    this.borderColor,
    this.hoverBorderColor,
    this.focusedBorderColor,
    this.focusedBorderWidth = 1.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 10),
    this.prefix,
    this.suffix,
    this.enabled = true,
    this.readOnly = false,
    this.obscureText = false,
    this.showBorder = true,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
    this.cursorColor,
    this.hintColor,
    this.textColor,
    this.autofocus = false,
    this.onTapOutside,
    this.fieldKey,
    this.hintKey,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hintText;
  final double height;
  final double fontSize;
  final BorderRadius borderRadius;
  final BorderRadius? focusedBorderRadius;
  final Color? fillColor;
  final Color? borderColor;
  final Color? hoverBorderColor;
  final Color? focusedBorderColor;
  final double focusedBorderWidth;
  final EdgeInsetsGeometry padding;
  final Widget? prefix;
  final Widget? suffix;
  final bool enabled;
  final bool readOnly;
  final bool obscureText;
  final bool showBorder;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;
  final Color? cursorColor;
  final Color? hintColor;
  final Color? textColor;
  final bool autofocus;
  final void Function(PointerDownEvent)? onTapOutside;
  final Key? fieldKey;

  /// Optional key for the painted placeholder, for tests that need its box.
  final Key? hintKey;

  @override
  State<BiliTextField> createState() => _BiliTextFieldState();
}

class _BiliTextFieldState extends State<BiliTextField> {
  bool _hover = false;
  FocusNode? _ownedFocus;
  TextEditingController? _ownedController;
  TextEditingController? _listenedController;
  final _hasText = ValueNotifier<bool>(false);

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownedFocus ??= FocusNode()..addListener(_onFocus));

  TextEditingController get _controller =>
      widget.controller ?? (_ownedController ??= TextEditingController());

  void _onFocus() {
    if (mounted) setState(() {});
  }

  void _onControllerChanged() {
    final hasText = _listenedController?.text.isNotEmpty ?? false;
    if (_hasText.value != hasText) _hasText.value = hasText;
  }

  void _attachController() {
    final controller = _controller;
    if (identical(controller, _listenedController)) return;
    _listenedController?.removeListener(_onControllerChanged);
    _listenedController = controller..addListener(_onControllerChanged);
    _onControllerChanged();
  }

  @override
  void initState() {
    super.initState();
    widget.focusNode?.addListener(_onFocus);
    _attachController();
  }

  @override
  void didUpdateWidget(covariant BiliTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_onFocus);
      widget.focusNode?.addListener(_onFocus);
      _ownedFocus?.dispose();
      _ownedFocus = null;
    }
    if (oldWidget.controller != widget.controller) {
      _ownedController?.dispose();
      _ownedController = null;
      _attachController();
    }
  }

  @override
  void dispose() {
    widget.focusNode?.removeListener(_onFocus);
    _listenedController?.removeListener(_onControllerChanged);
    _hasText.dispose();
    // Only dispose nodes this widget created; external ones are owned by the
    // parent so hover and focus state can survive rebuilds.
    _ownedFocus?.dispose();
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.enabled;
    final textColor =
        widget.textColor ?? cs.onSurface.withValues(alpha: enabled ? 1 : 0.6);
    final hintColor =
        widget.hintColor ?? cs.onSurfaceVariant.withValues(alpha: 0.8);
    final fill =
        widget.fillColor ??
        (enabled ? cs.surfaceContainerHigh : cs.surfaceContainer);
    final border = widget.borderColor ?? cs.outlineVariant;
    final focused = widget.focusedBorderColor ?? cs.primary;

    // Treat the whole visual box as part of the text field tap region. The
    // editor only covers its own line box, so padding, prefix and suffix taps
    // would otherwise be "outside" and unfocus the field on pointer down,
    // immediately before the inner GestureDetector refocuses it.
    return TextFieldTapRegion(
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.text : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          // The editor is only as tall as its line box, so the padding above and
          // below it would otherwise not focus the field on click. Sitting outside
          // the container makes the whole 30-44px box a hit target; inner
          // detectors (the editor itself, suffix buttons) win the gesture arena.
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => _focusNode.requestFocus() : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            height: widget.height,
            alignment: Alignment.center,
            padding: widget.padding,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: _focusNode.hasFocus && enabled
                  ? (widget.focusedBorderRadius ?? widget.borderRadius)
                  : widget.borderRadius,
              border: widget.showBorder
                  ? Border.all(
                      color: _focusNode.hasFocus && enabled
                          ? focused
                          : _hover && enabled
                          ? (widget.hoverBorderColor ?? border)
                          : border,
                      width: _focusNode.hasFocus && enabled
                          ? widget.focusedBorderWidth
                          : (border == Colors.transparent
                                ? widget.focusedBorderWidth
                                : 1),
                      strokeAlign: BorderSide.strokeAlignInside,
                    )
                  : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.prefix != null) ...[
                  widget.prefix!,
                  const SizedBox(width: 8),
                ],
                Expanded(child: _buildBareTextField(textColor, hintColor)),
                if (widget.suffix != null) ...[
                  const SizedBox(width: 6),
                  widget.suffix!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBareTextField(Color textColor, Color hintColor) {
    final style = TextStyle(
      fontSize: widget.fontSize,
      height: 1.2,
      leadingDistribution: TextLeadingDistribution.even,
      color: textColor,
    );
    return ValueListenableBuilder<bool>(
      valueListenable: _hasText,
      child: TextField(
        key: widget.fieldKey,
        controller: _controller,
        focusNode: _focusNode,
        enabled: widget.enabled,
        readOnly: widget.readOnly,
        obscureText: widget.obscureText,
        autofocus: widget.autofocus,
        maxLines: 1,
        textInputAction: widget.textInputAction,
        // No-op without a decoration, but kept so the intent is explicit and
        // the field behaves the same if a decoration is ever reintroduced.
        textAlignVertical: TextAlignVertical.center,
        cursorHeight: widget.fontSize * 1.15,
        cursorWidth: 1.6,
        cursorColor: widget.cursorColor,
        onTapOutside: widget.onTapOutside,
        style: style,
        strutStyle: StrutStyle(
          fontSize: widget.fontSize,
          height: 1.2,
          leading: 0,
          forceStrutHeight: true,
        ),
        // Deliberately null: an [InputDecorator] (even a collapsed one) offsets
        // the editable and sinks CJK glyphs below the visual centre.
        decoration: null,
        contextMenuBuilder: buildPiliEditableContextMenu,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      ),
      builder: (context, hasText, child) {
        // Keep the tree shape constant. Returning `child` directly once text is
        // present would reparent the editor (Stack -> builder child), so Flutter
        // deactivates its element on the first typed character: focus is dropped
        // and the IME connection is closed, which made the field stop accepting
        // input. The hint is only taken offstage instead of removed.
        return Stack(
          alignment: Alignment.centerLeft,
          children: [
            Offstage(
              offstage: hasText,
              child: IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Text(
                    widget.hintText,
                    key: widget.hintKey,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(color: hintColor),
                  ),
                ),
              ),
            ),
            child!,
          ],
        );
      },
    );
  }
}
