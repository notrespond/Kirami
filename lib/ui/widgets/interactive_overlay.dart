import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/player/player_session.dart';
import '../../models/interactive_video.dart';

/// M3E overlay for Bilibili Stein interactive videos rendered over the 16:9
/// player canvas: shows `is_show` variable chips, positioned or bottom-centered
/// floating branch pills with countdown progress, and leaf-ending actions.
class InteractivePlayerOverlay extends StatelessWidget {
  const InteractivePlayerOverlay({
    super.key,
    required this.session,
    required this.controlsVisible,
    required this.isFullscreen,
  });

  final PlayerSession session;
  final bool controlsVisible;
  final bool isFullscreen;

  @override
  Widget build(BuildContext context) {
    if (!session.isInteractive) return const SizedBox.shrink();
    final edge = session.interactiveEdge;
    return InteractiveStageOverlay(
      edge: edge,
      question: session.activeInteractiveQuestion,
      choices: session.activeInteractiveChoices,
      visibleVars: session.visibleInteractiveVars,
      isEnded: session.isInteractiveEnded,
      canBacktrack: session.canBacktrackInteractive,
      switching: session.switchingInteractiveBranch,
      countdownRemaining: session.interactiveCountdownRemaining,
      countdownTotal: session.interactiveCountdownTotal,
      interactiveError: session.interactiveError,
      controlsVisible: controlsVisible,
      isFullscreen: isFullscreen,
      onSelectChoice: (choice) =>
          unawaited(session.selectInteractiveChoice(choice)),
      onBacktrack: () {
        final list = session.interactiveStoryList;
        if (list.length >= 2) {
          unawaited(session.jumpToInteractiveNode(list[list.length - 2]));
        }
      },
      onRestart: () => unawaited(session.restartInteractiveStory()),
    );
  }
}

/// Stateless presentation layer for interactive video variables, floating
/// positioned or bottom-centered M3E choice capsules, and leaf-ending actions.
class InteractiveStageOverlay extends StatelessWidget {
  const InteractiveStageOverlay({
    super.key,
    required this.edge,
    required this.question,
    required this.choices,
    required this.visibleVars,
    required this.isEnded,
    required this.canBacktrack,
    required this.switching,
    required this.countdownRemaining,
    required this.countdownTotal,
    required this.interactiveError,
    required this.controlsVisible,
    required this.isFullscreen,
    required this.onSelectChoice,
    required this.onBacktrack,
    required this.onRestart,
  });

  final InteractiveEdgeInfo? edge;
  final InteractiveQuestion? question;
  final List<InteractiveChoice> choices;
  final List<InteractiveHiddenVar> visibleVars;
  final bool isEnded;
  final bool canBacktrack;
  final bool switching;
  final Duration countdownRemaining;
  final Duration countdownTotal;
  final String? interactiveError;
  final bool controlsVisible;
  final bool isFullscreen;
  final ValueChanged<InteractiveChoice> onSelectChoice;
  final VoidCallback onBacktrack;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final activeQuestion = question;
    final error = interactiveError;

    if (visibleVars.isEmpty &&
        activeQuestion == null &&
        !isEnded &&
        (error == null || error.isEmpty)) {
      return const SizedBox.shrink();
    }

    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (visibleVars.isNotEmpty)
            Positioned(
              left: 16,
              top: isFullscreen ? 64 : 14,
              right: 16,
              child: IgnorePointer(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final v in visibleVars) _InteractiveVarChip(variable: v),
                  ],
                ),
              ),
            ),
          if (error != null &&
              error.isNotEmpty &&
              activeQuestion == null &&
              !isEnded)
            Positioned(
              left: 16,
              bottom: controlsVisible ? 128 : 24,
              child: _InteractiveNoticeChip(message: error),
            ),
          if (activeQuestion != null && choices.isNotEmpty)
            _InteractiveQuestionLayer(
              question: activeQuestion,
              choices: choices,
              dimension: edge?.dimension ?? const Size(1920, 1080),
              controlsVisible: controlsVisible,
              isFullscreen: isFullscreen,
              switching: switching,
              remaining: countdownRemaining,
              total: countdownTotal,
              onSelect: onSelectChoice,
            )
          else if (isEnded)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              left: 20,
              right: 20,
              bottom: controlsVisible ? 128 : 28,
              child: Center(
                child: _InteractiveEndingBar(
                  title: edge?.title ?? '',
                  canBacktrack: canBacktrack,
                  busy: switching,
                  onBacktrack: onBacktrack,
                  onRestart: onRestart,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InteractiveVarChip extends StatelessWidget {
  const _InteractiveVarChip({required this.variable});

  final InteractiveHiddenVar variable;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = variable.name.isNotEmpty ? variable.name : variable.id;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            variable.formattedValue,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: cs.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _InteractiveNoticeChip extends StatelessWidget {
  const _InteractiveNoticeChip({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(15),
      ),
      alignment: Alignment.center,
      child: Text(
        message,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: cs.onSurface,
        ),
      ),
    );
  }
}

class _InteractiveQuestionLayer extends StatelessWidget {
  const _InteractiveQuestionLayer({
    required this.question,
    required this.choices,
    required this.dimension,
    required this.controlsVisible,
    required this.isFullscreen,
    required this.switching,
    required this.remaining,
    required this.total,
    required this.onSelect,
  });

  final InteractiveQuestion question;
  final List<InteractiveChoice> choices;
  final Size dimension;
  final bool controlsVisible;
  final bool isFullscreen;
  final bool switching;
  final Duration remaining;
  final Duration total;
  final ValueChanged<InteractiveChoice> onSelect;

  static bool shouldUsePositionedLayout(
    List<InteractiveChoice> choices,
    Size dimension,
  ) {
    if (choices.isEmpty) return false;
    final dimW = dimension.width > 0 ? dimension.width : 1920.0;
    final dimH = dimension.height > 0 ? dimension.height : 1080.0;
    final normalized = <Offset>[];
    for (final c in choices) {
      final rawX = c.x;
      final rawY = c.y;
      if (rawX == null || rawY == null) return false;
      if (rawX == 0 && rawY == 0) return false;
      final isNorm = rawX > 0 && rawX <= 1.0 && rawY > 0 && rawY <= 1.0;
      final nx = isNorm ? rawX : rawX / dimW;
      final ny = isNorm ? rawY : rawY / dimH;
      if (nx < 0.02 || nx > 0.98 || ny < 0.02 || ny > 0.98) {
        return false;
      }
      normalized.add(Offset(nx, ny));
    }
    if (normalized.length > 1) {
      final first = normalized.first;
      final anyDistinct = normalized.skip(1).any(
        (pt) => (pt - first).distance > 0.03,
      );
      if (!anyDistinct) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final hasHeader = question.title.isNotEmpty || total > Duration.zero;
    final positioned = shouldUsePositionedLayout(choices, dimension);
    if (!positioned) {
      return Stack(
        key: const Key('interactive-bottom-layout'),
        fit: StackFit.expand,
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            left: 20,
            right: 20,
            bottom: controlsVisible ? 128 : 28,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasHeader) ...[
                      _InteractiveQuestionHeader(
                        title: question.title,
                        remaining: remaining,
                        total: total,
                      ),
                      const SizedBox(height: 10),
                    ],
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (var i = 0; i < choices.length; i++)
                          _InteractiveChoicePill(
                            key: Key('interactive-choice-${choices[i].id}'),
                            index: i + 1,
                            choice: choices[i],
                            showDefaultTag:
                                choices[i].isDefault && total > Duration.zero,
                            enabled: !switching,
                            onTap: () => onSelect(choices[i]),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      key: const Key('interactive-positioned-layout'),
      builder: (context, constraints) {
        final stageW = constraints.maxWidth;
        final stageH = constraints.maxHeight;
        final dimW = dimension.width > 0 ? dimension.width : 1920.0;
        final dimH = dimension.height > 0 ? dimension.height : 1080.0;
        const horizontalPad = 16.0;
        final topSafe = isFullscreen ? 64.0 : 16.0;
        final bottomSafe =
            (controlsVisible ? 132.0 : 28.0) + (hasHeader ? 52.0 : 0.0);
        const pillHeight = 40.0;

        final rects = <Rect>[];
        for (final c in choices) {
          final rawX = c.x!;
          final rawY = c.y!;
          final isNorm = rawX > 0 && rawX <= 1.0 && rawY > 0 && rawY <= 1.0;
          final nx = isNorm ? rawX : rawX / dimW;
          final ny = isNorm ? rawY : rawY / dimH;
          final label = c.option.isEmpty ? '继续' : c.option;
          final estWidth = (label.runes.length * 14.0 + 62.0)
              .clamp(
                116.0,
                math.min(280.0, math.max(120.0, stageW - horizontalPad * 2)),
              )
              .toDouble();
          final maxLeft = math.max(
            horizontalPad,
            stageW - horizontalPad - estWidth,
          );
          final maxTop = math.max(topSafe, stageH - bottomSafe - pillHeight);
          final left = (nx * stageW - estWidth / 2).clamp(
            horizontalPad,
            maxLeft,
          );
          var top = (ny * stageH - pillHeight / 2).clamp(topSafe, maxTop);
          for (var guard = 0; guard < rects.length; guard++) {
            final prev = rects[guard];
            final candidate = Rect.fromLTWH(left, top, estWidth, pillHeight);
            if (candidate.overlaps(prev.inflate(6))) {
              final pushed = prev.bottom + 8;
              top = pushed <= maxTop
                  ? pushed
                  : math.max(topSafe, prev.top - pillHeight - 8);
            }
          }
          rects.add(Rect.fromLTWH(left, top, estWidth, pillHeight));
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < choices.length; i++)
              Positioned(
                left: rects[i].left,
                top: rects[i].top,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.min(
                      280.0,
                      math.max(120.0, stageW - horizontalPad * 2),
                    ),
                  ),
                  child: _InteractiveChoicePill(
                    key: Key('interactive-choice-${choices[i].id}'),
                    index: i + 1,
                    choice: choices[i],
                    showDefaultTag:
                        choices[i].isDefault && total > Duration.zero,
                    enabled: !switching,
                    onTap: () => onSelect(choices[i]),
                  ),
                ),
              ),
            if (hasHeader)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                left: 20,
                right: 20,
                bottom: controlsVisible ? 128 : 24,
                child: Center(
                  child: _InteractiveQuestionHeader(
                    title: question.title,
                    remaining: remaining,
                    total: total,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _InteractiveQuestionHeader extends StatelessWidget {
  const _InteractiveQuestionHeader({
    required this.title,
    required this.remaining,
    required this.total,
  });

  final String title;
  final Duration remaining;
  final Duration total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasTimer = total > Duration.zero;
    final ratio = hasTimer
        ? (remaining.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final sec = (remaining.inMilliseconds / 1000).ceil().clamp(0, 999);

    return Container(
      key: const Key('interactive-question-header'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title.isNotEmpty)
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              if (title.isNotEmpty && hasTimer) const SizedBox(width: 10),
              if (hasTimer)
                Text(
                  '${sec}s',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: cs.primary,
                  ),
                ),
            ],
          ),
          if (hasTimer) ...[
            const SizedBox(height: 5),
            SizedBox(
              width: title.isNotEmpty ? 180 : 96,
              height: 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(1.5),
                child: LinearProgressIndicator(
                  value: ratio,
                  backgroundColor: cs.surfaceContainerHighest,
                  color: cs.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _InteractiveChoicePill extends StatefulWidget {
  const _InteractiveChoicePill({
    super.key,
    required this.index,
    required this.choice,
    required this.showDefaultTag,
    required this.enabled,
    required this.onTap,
  });

  final int index;
  final InteractiveChoice choice;
  final bool showDefaultTag;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_InteractiveChoicePill> createState() => _InteractiveChoicePillState();
}

class _InteractiveChoicePillState extends State<_InteractiveChoicePill> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final highlighted = widget.showDefaultTag;
    final baseBg = highlighted
        ? cs.secondaryContainer.withValues(alpha: 0.94)
        : cs.surfaceContainerHigh.withValues(alpha: 0.94);
    final bg = !widget.enabled
        ? cs.surfaceContainer.withValues(alpha: 0.72)
        : _pressed
        ? Color.alphaBlend(cs.primary.withValues(alpha: 0.16), baseBg)
        : _hovered
        ? Color.alphaBlend(cs.primary.withValues(alpha: 0.10), baseBg)
        : baseBg;
    final fg = highlighted ? cs.onSecondaryContainer : cs.onSurface;
    final radius = _pressed ? 10.0 : (_hovered ? 14.0 : 20.0);
    final label = widget.choice.option.isEmpty
        ? '选项 ${widget.index}'
        : widget.choice.option;

    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered || _pressed) {
          setState(() {
            _hovered = false;
            _pressed = false;
          });
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.enabled
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapUp: widget.enabled
            ? (_) => setState(() => _pressed = false)
            : null,
        onTapCancel: () {
          if (_pressed) setState(() => _pressed = false);
        },
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: highlighted
                      ? cs.primary.withValues(alpha: 0.18)
                      : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${widget.index}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: highlighted ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
              if (widget.showDefaultTag) ...[
                const SizedBox(width: 6),
                Text(
                  '默认',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: cs.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _InteractiveEndingBar extends StatelessWidget {
  const _InteractiveEndingBar({
    required this.title,
    required this.canBacktrack,
    required this.busy,
    required this.onBacktrack,
    required this.onRestart,
  });

  final String title;
  final bool canBacktrack;
  final bool busy;
  final VoidCallback onBacktrack;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final statusText = title.isNotEmpty ? '已抵达结局 · $title' : '已抵达互动结局';

    return Container(
      key: const Key('interactive-ending-bar'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.flag_rounded, size: 16, color: cs.primary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              statusText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: cs.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (canBacktrack) ...[
            _EndingPillButton(
              key: const Key('interactive-ending-back-btn'),
              label: '上一节点',
              icon: Icons.undo_rounded,
              primary: false,
              enabled: !busy,
              onTap: onBacktrack,
            ),
            const SizedBox(width: 6),
          ],
          _EndingPillButton(
            key: const Key('interactive-ending-restart-btn'),
            label: '从头重玩',
            icon: Icons.replay_rounded,
            primary: true,
            enabled: !busy,
            onTap: onRestart,
          ),
        ],
      ),
    );
  }
}

class _EndingPillButton extends StatefulWidget {
  const _EndingPillButton({
    super.key,
    required this.label,
    required this.icon,
    required this.primary,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool primary;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_EndingPillButton> createState() => _EndingPillButtonState();
}

class _EndingPillButtonState extends State<_EndingPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseBg = widget.primary
        ? cs.primaryContainer
        : cs.surfaceContainerHighest;
    final bg = _hovered
        ? Color.alphaBlend(cs.onSurface.withValues(alpha: 0.08), baseBg)
        : baseBg;
    final fg = widget.primary ? cs.onPrimaryContainer : cs.onSurface;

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
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(_hovered ? 12 : 16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
