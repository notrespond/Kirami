import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/content/bili_emote_parser.dart';
import '../../core/widgets/pili_loader.dart';
import '../../core/widgets/pili_text_context_menu.dart';
import '../../core/widgets/pili_toast.dart';
import '../../models/comment_item.dart';
import '../../providers/content_providers.dart';
import 'bili_network_image.dart';

/// YouTube-style underline comment / reply composer with animated M3E actions
/// and an optional Bilibili emote picker popover.
class YouTubeCommentComposer extends ConsumerStatefulWidget {
  const YouTubeCommentComposer({
    super.key,
    required this.avatarUrl,
    this.avatarFallback = '我',
    this.hintText = '添加评论…',
    this.submitLabel = '评论',
    this.compact = false,
    this.autofocus = false,
    this.alwaysShowActions = false,
    this.fieldKey,
    this.onInsertTimecode,
    this.onCancel,
    this.onSubmit,
    this.onSubmitWithEmotes,
  }) : assert(onSubmit != null || onSubmitWithEmotes != null);

  final String avatarUrl;
  final String avatarFallback;
  final String hintText;
  final String submitLabel;
  final bool compact;
  final bool autofocus;
  final bool alwaysShowActions;
  final Key? fieldKey;
  final String Function()? onInsertTimecode;
  final VoidCallback? onCancel;
  final Future<void> Function(String text)? onSubmit;
  final Future<void> Function(String text, List<CommentEmote> emotes)?
  onSubmitWithEmotes;

  @override
  ConsumerState<YouTubeCommentComposer> createState() =>
      YouTubeCommentComposerState();
}

/// [TextEditingController] that renders recognized Bilibili image emotes
/// inline inside [TextField] using `\uFFFC` placeholders while serializing
/// back to raw `[emote]` keys on submit, copy, or cut.
class CommentEmoteTextEditingController extends TextEditingController {
  CommentEmoteTextEditingController({super.text});

  static const String placeholder = '\uFFFC';
  static const int _placeholderUnit = 0xFFFC;
  static final RegExp _emoteTokenPattern = RegExp(r'\[[^\[\]\r\n]{1,32}\]');

  Map<String, CommentEmote> _emoteLookup = const {};
  final List<CommentEmote> _activeEmotes = [];
  String _trackedText = '';

  bool get hasEmotes => _activeEmotes.isNotEmpty;

  List<CommentEmote> get activeEmotes => List.unmodifiable(_activeEmotes);

  String get rawCommentText => encodeRange(0, value.text.length);

  void updateEmoteCatalog(List<CommentEmotePackage> packages) {
    final next = <String, CommentEmote>{};
    for (final pkg in packages) {
      for (final emote in pkg.emotes) {
        if (emote.key.isNotEmpty && emote.isImage) {
          next.putIfAbsent(emote.key, () => emote);
        }
      }
    }
    if (next.isEmpty) return;
    var changed = next.length != _emoteLookup.length;
    if (!changed) {
      for (final entry in next.entries) {
        if (_emoteLookup[entry.key]?.url != entry.value.url) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;
    _emoteLookup = next;
    if (_trackedText.contains('[')) {
      _convertRawEmotesInCurrentValue();
    } else if (_activeEmotes.isNotEmpty) {
      notifyListeners();
    }
  }

  void insertEmote(CommentEmote emote) {
    if (emote.key.isEmpty) return;
    if (!emote.isImage) {
      insertPlainText(emote.key);
      return;
    }
    if (_emoteLookup[emote.key]?.url != emote.url) {
      _emoteLookup = {..._emoteLookup, emote.key: emote};
    }
    final currentText = _trackedText;
    final selection = value.selection;
    final rawStart = selection.isValid ? selection.start : currentText.length;
    final rawEnd = selection.isValid ? selection.end : currentText.length;
    final start = rawStart.clamp(0, currentText.length);
    final end = rawEnd.clamp(start, currentText.length);
    final beforeCount = _countPlaceholders(currentText, 0, start);
    final removedCount = _countPlaceholders(currentText, start, end);
    _activeEmotes.replaceRange(beforeCount, beforeCount + removedCount, [
      emote,
    ]);
    final nextText = currentText.replaceRange(start, end, placeholder);
    _trackedText = nextText;
    super.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + 1),
    );
  }

  void insertPlainText(String insertion) {
    if (insertion.isEmpty) return;
    final currentText = value.text;
    final selection = value.selection;
    final rawStart = selection.isValid ? selection.start : currentText.length;
    final rawEnd = selection.isValid ? selection.end : currentText.length;
    final start = rawStart.clamp(0, currentText.length);
    final end = rawEnd.clamp(start, currentText.length);
    value = TextEditingValue(
      text: currentText.replaceRange(start, end, insertion),
      selection: TextSelection.collapsed(offset: start + insertion.length),
    );
  }

  String encodeRange(int start, int end) {
    final text = value.text;
    final safeStart = start.clamp(0, text.length);
    final safeEnd = end.clamp(safeStart, text.length);
    if (safeStart == safeEnd) return '';
    if (_activeEmotes.isEmpty) return text.substring(safeStart, safeEnd);

    final out = StringBuffer();
    var emoteIndex = _countPlaceholders(text, 0, safeStart);
    var runStart = safeStart;
    for (var i = safeStart; i < safeEnd; i++) {
      if (text.codeUnitAt(i) == _placeholderUnit &&
          emoteIndex < _activeEmotes.length) {
        if (i > runStart) {
          out.write(text.substring(runStart, i));
        }
        out.write(_activeEmotes[emoteIndex++].key);
        runStart = i + 1;
      }
    }
    if (runStart < safeEnd) {
      out.write(text.substring(runStart, safeEnd));
    }
    return out.toString();
  }

  @override
  void clear() {
    _activeEmotes.clear();
    _trackedText = '';
    super.clear();
  }

  @override
  set value(TextEditingValue newValue) {
    final oldText = _trackedText;
    final incomingText = newValue.text;
    if (incomingText == oldText) {
      super.value = newValue;
      return;
    }

    // Align common prefix and suffix on UTF-16 code units, capping prefix at
    // the collapsed post-delete cursor so deleting one of two adjacent
    // identical emote placeholders removes the actual one the cursor targeted.
    var prefix = 0;
    final minLength = math.min(oldText.length, incomingText.length);
    while (prefix < minLength &&
        oldText.codeUnitAt(prefix) == incomingText.codeUnitAt(prefix)) {
      prefix++;
    }
    if (incomingText.length < oldText.length &&
        newValue.selection.isValid &&
        newValue.selection.isCollapsed) {
      prefix = math.min(prefix, newValue.selection.start.clamp(0, prefix));
    }

    var suffix = 0;
    final oldRemaining = oldText.length - prefix;
    final newRemaining = incomingText.length - prefix;
    final maxSuffix = math.min(oldRemaining, newRemaining);
    while (suffix < maxSuffix &&
        oldText.codeUnitAt(oldText.length - 1 - suffix) ==
            incomingText.codeUnitAt(incomingText.length - 1 - suffix)) {
      suffix++;
    }

    final oldEnd = oldText.length - suffix;
    final newEnd = incomingText.length - suffix;
    final beforeCount = _countPlaceholders(oldText, 0, prefix);
    final removedCount = _countPlaceholders(oldText, prefix, oldEnd);
    final insertedRaw = incomingText.substring(prefix, newEnd);
    final tokenized = _tokenizeInsertedSegment(
      insertedRaw,
      composingOffsetStart: newValue.composing.isValid
          ? newValue.composing.start - prefix
          : null,
      composingOffsetEnd: newValue.composing.isValid
          ? newValue.composing.end - prefix
          : null,
    );

    _activeEmotes.replaceRange(
      beforeCount,
      beforeCount + removedCount,
      tokenized.emotes,
    );

    if (tokenized.text == insertedRaw) {
      _trackedText = incomingText;
      super.value = newValue;
      return;
    }

    final delta = tokenized.text.length - insertedRaw.length;
    final finalText =
        '${incomingText.substring(0, prefix)}${tokenized.text}${incomingText.substring(newEnd)}';
    int adjustOffset(int offset) {
      if (offset < 0) return offset;
      if (offset <= prefix) return offset;
      if (offset >= newEnd) {
        return (offset + delta).clamp(0, finalText.length);
      }
      return tokenized.mapOffset(offset - prefix, prefix).clamp(
            0,
            finalText.length,
          );
    }

    _trackedText = finalText;
    super.value = TextEditingValue(
      text: finalText,
      selection: newValue.selection.isValid
          ? TextSelection(
              baseOffset: adjustOffset(newValue.selection.baseOffset),
              extentOffset: adjustOffset(newValue.selection.extentOffset),
              affinity: newValue.selection.affinity,
              isDirectional: newValue.selection.isDirectional,
            )
          : newValue.selection,
      composing: newValue.composing.isValid
          ? TextRange(
              start: adjustOffset(newValue.composing.start),
              end: adjustOffset(newValue.composing.end),
            )
          : TextRange.empty,
    );
  }

  void _convertRawEmotesInCurrentValue() {
    if (_emoteLookup.isEmpty) return;
    final current = value;
    final tokenized = _tokenizeInsertedSegment(
      current.text,
      existingEmotes: _activeEmotes,
      composingOffsetStart: current.composing.isValid
          ? current.composing.start
          : null,
      composingOffsetEnd: current.composing.isValid
          ? current.composing.end
          : null,
    );
    if (tokenized.text == current.text) return;
    _activeEmotes
      ..clear()
      ..addAll(tokenized.emotes);
    _trackedText = tokenized.text;
    super.value = TextEditingValue(
      text: tokenized.text,
      selection: current.selection.isValid
          ? TextSelection(
              baseOffset: tokenized
                  .mapOffset(current.selection.baseOffset, 0)
                  .clamp(0, tokenized.text.length),
              extentOffset: tokenized
                  .mapOffset(current.selection.extentOffset, 0)
                  .clamp(0, tokenized.text.length),
              affinity: current.selection.affinity,
              isDirectional: current.selection.isDirectional,
            )
          : current.selection,
      composing: TextRange.empty,
    );
  }

  _TokenizedSegment _tokenizeInsertedSegment(
    String raw, {
    List<CommentEmote>? existingEmotes,
    int? composingOffsetStart,
    int? composingOffsetEnd,
  }) {
    if (raw.isEmpty) {
      return _TokenizedSegment(text: raw, emotes: const [], offsetMap: const [0]);
    }
    final out = StringBuffer();
    final emotes = <CommentEmote>[];
    final offsetMap = List<int>.filled(raw.length + 1, 0);
    var outLen = 0;
    var existingIdx = 0;
    var i = 0;

    bool overlapsComposing(int start, int end) {
      if (composingOffsetStart == null || composingOffsetEnd == null) {
        return false;
      }
      return start < composingOffsetEnd && end > composingOffsetStart;
    }

    while (i < raw.length) {
      offsetMap[i] = outLen;
      final unit = raw.codeUnitAt(i);
      if (unit == _placeholderUnit) {
        if (existingEmotes != null && existingIdx < existingEmotes.length) {
          emotes.add(existingEmotes[existingIdx++]);
          out.write(placeholder);
          outLen += 1;
        }
        // Orphan placeholders from external clipboards are dropped cleanly.
        i++;
        continue;
      }
      if (unit == 0x5B /* '[' */ && _emoteLookup.isNotEmpty) {
        final match = _emoteTokenPattern.matchAsPrefix(raw, i);
        if (match != null && !overlapsComposing(match.start, match.end)) {
          final emote = _emoteLookup[match.group(0)!];
          if (emote != null) {
            for (var k = match.start; k < match.end; k++) {
              offsetMap[k] = outLen;
            }
            emotes.add(emote);
            out.write(placeholder);
            outLen += 1;
            i = match.end;
            continue;
          }
        }
      }
      out.writeCharCode(unit);
      outLen += 1;
      i++;
    }
    offsetMap[raw.length] = outLen;
    return _TokenizedSegment(
      text: out.toString(),
      emotes: emotes,
      offsetMap: offsetMap,
    );
  }

  static int _countPlaceholders(String text, [int start = 0, int? end]) {
    final limit = end ?? text.length;
    var count = 0;
    for (var i = start; i < limit; i++) {
      if (text.codeUnitAt(i) == _placeholderUnit) count++;
    }
    return count;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final currentText = value.text;
    if (_activeEmotes.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    final composing = withComposing ? value.composing : TextRange.empty;
    final hasComposing =
        composing.isValid && !composing.isCollapsed && withComposing;
    final composingStyle = (style ?? const TextStyle()).merge(
      const TextStyle(decoration: TextDecoration.underline),
    );
    final children = <InlineSpan>[];
    var emoteIdx = 0;
    var runStart = 0;

    void flushTextRun(int start, int end) {
      if (end <= start) return;
      if (!hasComposing || end <= composing.start || start >= composing.end) {
        children.add(TextSpan(text: currentText.substring(start, end), style: style));
        return;
      }
      final compStart = composing.start.clamp(start, end);
      final compEnd = composing.end.clamp(compStart, end);
      if (compStart > start) {
        children.add(
          TextSpan(text: currentText.substring(start, compStart), style: style),
        );
      }
      if (compEnd > compStart) {
        children.add(
          TextSpan(
            text: currentText.substring(compStart, compEnd),
            style: composingStyle,
          ),
        );
      }
      if (end > compEnd) {
        children.add(
          TextSpan(text: currentText.substring(compEnd, end), style: style),
        );
      }
    }

    for (var i = 0; i < currentText.length; i++) {
      if (currentText.codeUnitAt(i) == _placeholderUnit &&
          emoteIdx < _activeEmotes.length) {
        flushTextRun(runStart, i);
        final emote = _activeEmotes[emoteIdx++];
        final isLarge = emote.height >= 36 || emote.width >= 36;
        final displayHeight = isLarge ? 26.0 : 20.0;
        final aspect = emote.height > 0
            ? (emote.width / emote.height).clamp(0.5, 2.0)
            : 1.0;
        final displayWidth = displayHeight * aspect;
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: CommentEmoteSpanBox(
              url: emote.url,
              width: displayWidth,
              height: displayHeight,
            ),
          ),
        );
        runStart = i + 1;
      }
    }
    flushTextRun(runStart, currentText.length);
    return TextSpan(style: style, children: children);
  }
}

class _TokenizedSegment {
  const _TokenizedSegment({
    required this.text,
    required this.emotes,
    required this.offsetMap,
  });

  final String text;
  final List<CommentEmote> emotes;
  final List<int> offsetMap;

  int mapOffset(int localOffset, int base) {
    final safe = localOffset.clamp(0, offsetMap.length - 1);
    return base + offsetMap[safe];
  }
}

class YouTubeCommentComposerState
    extends ConsumerState<YouTubeCommentComposer> {
  final _controller = CommentEmoteTextEditingController();
  late final FocusNode _focusNode;
  final _emoteButtonKey = GlobalKey();
  OverlayEntry? _emoteOverlay;
  bool _sending = false;
  bool _focused = false;
  bool _activated = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(
      debugLabel: widget.compact
          ? 'YouTube inline reply input'
          : 'YouTube comment input',
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          if (_emoteOverlay != null) {
            _closeEmotePicker();
            return KeyEventResult.handled;
          }
          _cancel();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    _focusNode.addListener(_onFocusChange);
    _controller.addListener(_onTextChange);
    if (widget.autofocus) {
      _activated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _closeEmotePicker(setStateAfter: false);
    _focusNode
      ..removeListener(_onFocusChange)
      ..dispose();
    _controller
      ..removeListener(_onTextChange)
      ..dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!mounted) return;
    final hasFocus = _focusNode.hasFocus;
    setState(() {
      _focused = hasFocus;
      if (hasFocus) _activated = true;
    });
  }

  void _onTextChange() {
    if (mounted) setState(() {});
  }

  void focusInput() {
    if (!mounted) return;
    setState(() => _activated = true);
    _focusNode.requestFocus();
  }

  void clear() {
    _controller.clear();
    if (mounted) {
      setState(() {
        _activated = false;
        _focused = false;
      });
    }
  }

  void _cancel() {
    _closeEmotePicker();
    _controller.clear();
    _focusNode.unfocus();
    setState(() => _activated = false);
    widget.onCancel?.call();
  }

  void _insertText(String insertion) {
    _controller.insertPlainText(insertion);
    _focusNode.requestFocus();
  }

  void _insertEmote(CommentEmote emote) {
    _controller.insertEmote(emote);
    _focusNode.requestFocus();
  }

  void _insertTimecode() {
    final fn = widget.onInsertTimecode;
    if (fn == null) return;
    final stamp = fn();
    final needLeadingSpace =
        _controller.text.isNotEmpty && !_controller.text.endsWith(' ');
    _insertText('${needLeadingSpace ? ' ' : ''}$stamp ');
  }

  Future<void> _submit() async {
    final text = _controller.rawCommentText.trim();
    if (text.isEmpty || _sending) return;
    _closeEmotePicker();
    setState(() => _sending = true);
    try {
      final richSubmit = widget.onSubmitWithEmotes;
      if (richSubmit != null) {
        await richSubmit(text, List<CommentEmote>.of(_controller.activeEmotes));
      } else {
        await widget.onSubmit!(text);
      }
      if (!mounted) return;
      _controller.clear();
      _focusNode.unfocus();
      setState(() => _activated = false);
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        error.toString(),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _toggleEmotePicker() {
    if (_emoteOverlay != null) {
      _closeEmotePicker();
      return;
    }
    final anchorContext = _emoteButtonKey.currentContext;
    if (anchorContext == null) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchorRect = box.localToGlobal(Offset.zero) & box.size;
    final overlay = Overlay.of(context, rootOverlay: true);

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _EmotePickerOverlay(
        anchorRect: anchorRect,
        onSelect: _insertEmote,
        onClose: _closeEmotePicker,
      ),
    );
    _emoteOverlay = entry;
    overlay.insert(entry);
    setState(() => _activated = true);
  }

  void _closeEmotePicker({bool setStateAfter = true}) {
    final entry = _emoteOverlay;
    if (entry == null) return;
    _emoteOverlay = null;
    if (entry.mounted) entry.remove();
    entry.dispose();
    if (setStateAfter && mounted) setState(() {});
  }

  void _copyEncodedSelection({required bool cut}) {
    final selection = _controller.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    final encoded = _controller.encodeRange(selection.start, selection.end);
    unawaited(Clipboard.setData(ClipboardData(text: encoded)));
    if (!cut) return;
    final currentText = _controller.text;
    _controller.value = TextEditingValue(
      text: currentText.replaceRange(selection.start, selection.end, ''),
      selection: TextSelection.collapsed(offset: selection.start),
    );
  }

  Widget _buildContextMenu(
    BuildContext menuContext,
    EditableTextState editableTextState,
  ) {
    if (!_controller.hasEmotes) {
      return buildPiliEditableContextMenu(menuContext, editableTextState);
    }
    final items = [
      for (final item in editableTextState.contextMenuButtonItems)
        if (item.type == ContextMenuButtonType.copy)
          ContextMenuButtonItem(
            type: item.type,
            label: item.label,
            onPressed: () {
              _copyEncodedSelection(cut: false);
              editableTextState.hideToolbar(false);
            },
          )
        else if (item.type == ContextMenuButtonType.cut)
          ContextMenuButtonItem(
            type: item.type,
            label: item.label,
            onPressed: () {
              _copyEncodedSelection(cut: true);
              editableTextState.hideToolbar(false);
            },
          )
        else
          item,
    ];
    return buildPiliContextMenuFromItems(
      menuContext,
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_activated ||
        _focused ||
        _emoteOverlay != null ||
        _controller.text.contains('[')) {
      final packages = ref.watch(replyEmotePackagesProvider).asData?.value;
      if (packages != null && packages.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _controller.updateEmoteCatalog(packages);
        });
      }
    }
    final showActions =
        widget.alwaysShowActions ||
        _focused ||
        _activated ||
        _controller.text.isNotEmpty ||
        _emoteOverlay != null;
    final canSubmit = _controller.text.trim().isNotEmpty && !_sending;
    final avatarSize = widget.compact ? 24.0 : 40.0;
    final avatarGap = widget.compact ? 12.0 : 16.0;
    final buttonHeight = widget.compact ? 30.0 : 34.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: widget.compact ? 4 : 0),
          child: SizedBox(
            width: avatarSize,
            height: avatarSize,
            child: ClipOval(
              child: widget.avatarUrl.isEmpty
                  ? ColoredBox(
                      color: cs.surfaceContainerHigh,
                      child: Center(
                        child: Text(
                          widget.avatarFallback.isNotEmpty
                              ? widget.avatarFallback.characters.first
                              : '我',
                          style: TextStyle(
                            fontSize: widget.compact ? 11 : 14,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : BiliNetworkImage(
                      url: widget.avatarUrl,
                      memCacheWidth: 96,
                      preset: BiliImagePreset.avatar,
                      fallbackText: widget.avatarFallback,
                      fadeInDuration: Duration.zero,
                      fadeOutDuration: Duration.zero,
                    ),
            ),
          ),
        ),
        SizedBox(width: avatarGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: focusInput,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: widget.compact ? 4 : 6,
                      ),
                      child: Actions(
                        actions: <Type, Action<Intent>>{
                          CopySelectionTextIntent:
                              CallbackAction<CopySelectionTextIntent>(
                            onInvoke: (intent) {
                              _copyEncodedSelection(
                                cut: intent.collapseSelection,
                              );
                              return null;
                            },
                          ),
                        },
                        child: TextField(
                          key: widget.fieldKey,
                          controller: _controller,
                          focusNode: _focusNode,
                          minLines: 1,
                          maxLines: 5,
                          textInputAction: TextInputAction.newline,
                          contextMenuBuilder: _buildContextMenu,
                          style: TextStyle(
                            fontSize: widget.compact ? 13 : 14,
                            height: 1.45,
                            color: cs.onSurface,
                          ),
                          decoration: InputDecoration.collapsed(
                            hintText: widget.hintText,
                            hintStyle: TextStyle(
                              fontSize: widget.compact ? 13 : 14,
                              color: cs.onSurfaceVariant.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      key: const Key('comment-composer-underline'),
                      height: 1,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final duration = MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 180);
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: cs.outlineVariant.withValues(alpha: 0.35),
                              ),
                              Align(
                                alignment: Alignment.center,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(end: _focused ? 1.0 : 0.0),
                                  duration: duration,
                                  curve: Curves.easeOutCubic,
                                  builder: (context, value, _) {
                                    final factor = value.clamp(0.0, 1.0);
                                    if (factor <= 0.001) {
                                      return const SizedBox.shrink();
                                    }
                                    return Container(
                                      width: constraints.maxWidth * factor,
                                      height: 1,
                                      color: cs.primary.withValues(alpha: factor),
                                    );
                                  },
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                reverseDuration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                clipBehavior: Clip.hardEdge,
                child: AnimatedOpacity(
                  key: const Key('comment-composer-actions-opacity'),
                  opacity: showActions ? 1.0 : 0.0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
                  child: showActions
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Row(
                            children: [
                              _ComposerIconButton(
                                key: _emoteButtonKey,
                                icon: Icons.sentiment_satisfied_alt_rounded,
                                tooltip: '表情包',
                                active: _emoteOverlay != null,
                                onTap: _toggleEmotePicker,
                              ),
                              if (widget.onInsertTimecode != null) ...[
                                const SizedBox(width: 6),
                                _ComposerToolPill(
                                  key: const Key('comment-insert-timecode'),
                                  icon: Icons.schedule_rounded,
                                  label: '+时间点',
                                  onTap: _insertTimecode,
                                ),
                              ],
                              const Spacer(),
                              _M3eComposerActionPill(
                                label: '取消',
                                height: buttonHeight,
                                primary: false,
                                enabled: !_sending,
                                onTap: _cancel,
                              ),
                              const SizedBox(width: 8),
                              _M3eComposerActionPill(
                                label: widget.submitLabel,
                                height: buttonHeight,
                                primary: true,
                                enabled: canSubmit,
                                loading: _sending,
                                onTap: () => unawaited(_submit()),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox(width: double.infinity, height: 0),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Mobile modal reply sheet pinned above the soft keyboard with
/// `useRootNavigator: true` so bottom navigation never jumps.
Future<void> showMobileReplySheet(
  BuildContext context, {
  required String avatarUrl,
  required String replyToName,
  String Function()? onInsertTimecode,
  Future<void> Function(String text)? onSubmit,
  Future<void> Function(String text, List<CommentEmote> emotes)?
  onSubmitWithEmotes,
}) async {
  assert(onSubmit != null || onSubmitWithEmotes != null);
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
      final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 14, 16, 14 + bottomInset),
        child: SafeArea(
          top: false,
          child: YouTubeCommentComposer(
            avatarUrl: avatarUrl,
            hintText: '回复 @$replyToName…',
            submitLabel: '回复',
            compact: true,
            autofocus: true,
            alwaysShowActions: true,
            onInsertTimecode: onInsertTimecode,
            onCancel: () => Navigator.of(sheetContext).pop(),
            onSubmit: onSubmit == null
                ? null
                : (text) async {
                    await onSubmit(text);
                    if (sheetContext.mounted) {
                      Navigator.of(sheetContext).pop();
                    }
                  },
            onSubmitWithEmotes: onSubmitWithEmotes == null
                ? null
                : (text, emotes) async {
                    await onSubmitWithEmotes(text, emotes);
                    if (sheetContext.mounted) {
                      Navigator.of(sheetContext).pop();
                    }
                  },
          ),
        ),
      );
    },
  );
}

class _ComposerIconButton extends StatefulWidget {
  const _ComposerIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_ComposerIconButton> createState() => _ComposerIconButtonState();
}

class _ComposerIconButtonState extends State<_ComposerIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.active
        ? cs.primaryContainer
        : _hovered
        ? cs.surfaceContainerHigh
        : Colors.transparent;
    final fg = widget.active ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(_hovered ? 10 : 16),
            ),
            child: Icon(widget.icon, size: 18, color: fg),
          ),
        ),
      ),
    );
  }
}

class _ComposerToolPill extends StatefulWidget {
  const _ComposerToolPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_ComposerToolPill> createState() => _ComposerToolPillState();
}

class _ComposerToolPillState extends State<_ComposerToolPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? cs.surfaceContainerHighest
                : cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(_hovered ? 10 : 14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 13, color: cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _M3eComposerActionPill extends StatefulWidget {
  const _M3eComposerActionPill({
    required this.label,
    required this.height,
    required this.primary,
    required this.enabled,
    this.loading = false,
    required this.onTap,
  });

  final String label;
  final double height;
  final bool primary;
  final bool enabled;
  final bool loading;
  final VoidCallback onTap;

  @override
  State<_M3eComposerActionPill> createState() =>
      _M3eComposerActionPillState();
}

class _M3eComposerActionPillState extends State<_M3eComposerActionPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final restRadius = widget.height / 2;
    final hoverRadius = _hovered && widget.enabled ? 10.0 : restRadius;

    final Color bg;
    final Color fg;
    if (widget.primary) {
      if (widget.enabled) {
        bg = _hovered ? Color.lerp(cs.primary, cs.onPrimary, 0.1)! : cs.primary;
        fg = cs.onPrimary;
      } else {
        bg = cs.onSurface.withValues(alpha: 0.08);
        fg = cs.onSurfaceVariant.withValues(alpha: 0.45);
      }
    } else {
      bg = _hovered && widget.enabled
          ? cs.surfaceContainerHigh
          : Colors.transparent;
      fg = widget.enabled
          ? cs.onSurface
          : cs.onSurfaceVariant.withValues(alpha: 0.45);
    }

    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(hoverRadius),
          ),
          child: widget.loading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: PiliLoader.micro(color: fg),
                )
              : Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: fg,
                  ),
                ),
        ),
      ),
    );
  }
}

class _EmotePickerOverlay extends ConsumerStatefulWidget {
  const _EmotePickerOverlay({
    required this.anchorRect,
    required this.onSelect,
    required this.onClose,
  });

  final Rect anchorRect;
  final ValueChanged<CommentEmote> onSelect;
  final VoidCallback onClose;

  @override
  ConsumerState<_EmotePickerOverlay> createState() =>
      _EmotePickerOverlayState();
}

class _EmotePickerOverlayState extends ConsumerState<_EmotePickerOverlay> {
  int _selectedPackage = 0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    const panelWidth = 310.0;
    const panelHeight = 250.0;

    final left = widget.anchorRect.left.clamp(
      12.0,
      (screen.width - panelWidth - 12).clamp(12.0, double.infinity),
    );
    final openBelow =
        widget.anchorRect.bottom + 8 + panelHeight <= screen.height - 12;
    final top = openBelow
        ? widget.anchorRect.bottom + 8
        : (widget.anchorRect.top - 8 - panelHeight).clamp(
            12.0,
            screen.height - panelHeight - 12,
          );

    final packagesAsync = ref.watch(replyEmotePackagesProvider);

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onClose,
          ),
        ),
        Positioned(
          left: left,
          top: top,
          width: panelWidth,
          height: panelHeight,
          child: Material(
            color: cs.surfaceContainerHigh,
            elevation: 8,
            shadowColor: cs.shadow.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: packagesAsync.when(
              loading: () => const Center(child: PiliLoader.micro()),
              error: (_, _) => Center(
                child: Text(
                  '表情加载失败',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
              data: (packages) {
                if (packages.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        '暂无可用表情包（登录后可同步个人表情）',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  );
                }
                final index = _selectedPackage.clamp(0, packages.length - 1);
                final current = packages[index];
                return Column(
                  children: [
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        itemCount: packages.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 4),
                        itemBuilder: (context, i) {
                          final pkg = packages[i];
                          final selected = i == index;
                          return MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() => _selectedPackage = i),
                              child: Container(
                                height: 28,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selected
                                      ? cs.primaryContainer
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: pkg.hasImageLogo
                                    ? BiliNetworkImage(
                                        url: pkg.url,
                                        width: 20,
                                        height: 20,
                                        memCacheWidth: 64,
                                        preset: BiliImagePreset.original,
                                        fit: BoxFit.contain,
                                      )
                                    : Text(
                                        pkg.text,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: selected
                                              ? cs.onPrimaryContainer
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.all(10),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 6,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                            ),
                        itemCount: current.emotes.length,
                        itemBuilder: (context, i) {
                          final emote = current.emotes[i];
                          return Tooltip(
                            message: emote.key,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => widget.onSelect(emote),
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerLowest
                                        .withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: emote.isImage
                                      ? BiliNetworkImage(
                                          url: emote.url,
                                          width: double.infinity,
                                          height: double.infinity,
                                          memCacheWidth: 96,
                                          preset: BiliImagePreset.original,
                                          fit: BoxFit.contain,
                                        )
                                      : Center(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              emote.key,
                                              maxLines: 1,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: cs.onSurface,
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
