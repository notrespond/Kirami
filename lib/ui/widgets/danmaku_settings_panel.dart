import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/network/api_exception.dart';
import '../../core/player/danmaku_mask_controller.dart';
import '../../core/player/player_session.dart';
import '../../models/danmaku_comment.dart';
import '../../models/danmaku_filter.dart';
import '../../models/danmaku_style.dart';
import 'bili_segmented_control.dart';
import 'bili_switch.dart';
import 'bili_text_field.dart';
import 'kirami_danmaku_slider.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

class DanmakuSettingsPanel extends StatefulWidget {
  const DanmakuSettingsPanel({
    super.key,
    required this.session,
    required this.maxWidth,
    required this.onClose,
  });

  final PlayerSession session;
  final double maxWidth;
  final VoidCallback onClose;

  @override
  State<DanmakuSettingsPanel> createState() => _DanmakuSettingsPanelState();
}

class _DanmakuSettingsPanelState extends State<DanmakuSettingsPanel>
    with SingleTickerProviderStateMixin {
  static const _colors = [
    Color(0xFFFFFFFF),
    Color(0xFFFE0302),
    Color(0xFFFFAA02),
    Color(0xFFFFD302),
    Color(0xFF00CD00),
    Color(0xFF00AEEC),
    Color(0xFFFB7299),
  ];

  final _filterController = TextEditingController();
  final _tagScrollCtrl = ScrollController();
  late final AnimationController _syncRotation;
  DanmakuFilterRuleType _filterType = DanmakuFilterRuleType.text;
  String? _filterError;
  String? _syncError;
  bool _syncing = false;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _syncRotation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void dispose() {
    _filterController.dispose();
    _tagScrollCtrl.dispose();
    _syncRotation.dispose();
    super.dispose();
  }

  void _addRule() {
    final value = _filterController.text.trim();
    if (value.isEmpty) return;
    if (_filterType == DanmakuFilterRuleType.regex &&
        !DanmakuFilter.isValidRegex(value)) {
      setState(() => _filterError = '正则表达式语法错误');
      return;
    }
    final session = widget.session;
    final next = session.filter.addRule(_filterType, value);
    if (identical(next, session.filter)) {
      setState(() => _filterError = '规则已存在');
      return;
    }
    session.updateFilter(next);
    unawaited(session.pushCloudFilterRule(_filterType, value));
    _filterController.clear();
    setState(() => _filterError = null);
  }

  void _removeRule(String value) {
    final session = widget.session;
    session.updateFilter(session.filter.removeRule(_filterType, value));
    unawaited(session.removeCloudFilterRule(_filterType, value));
    // The session notifies the surrounding dock, but the panel also owns this
    // list, so refresh immediately even when used standalone.
    setState(() {});
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncError = null;
    });
    _syncRotation.repeat();
    try {
      final count = await widget.session.syncCloudFilters();
      if (!mounted) return;
      if (count == 0) {
        setState(() => _syncError = '云端暂无屏蔽规则');
      } else {
        PiliToast.show(context, '已同步云端 $count 条屏蔽规则');
      }
    } catch (error) {
      if (!mounted) return;
      final message = switch (error) {
        BiliApiException(:final code) when code == -101 => '请先登录账号后再同步',
        BiliApiException(:final message) => message,
        StateError(:final message) => message,
        _ => '同步失败：$error',
      };
      setState(() => _syncError = message);
    } finally {
      if (mounted) {
        _syncRotation.stop();
        _syncRotation.value = 0;
        setState(() => _syncing = false);
      }
    }
  }

  List<String> _rulesFor(DanmakuFilter filter) => switch (_filterType) {
    DanmakuFilterRuleType.text => filter.textRules,
    DanmakuFilterRuleType.regex => filter.regexRules,
    DanmakuFilterRuleType.user => filter.userRules,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filter = widget.session.filter;
    final ruleCount =
        filter.textRules.length +
        filter.regexRules.length +
        filter.userRules.length;
    return Material(
      color: cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      elevation: 12,
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: math.min(340.0, widget.maxWidth),
        constraints: const BoxConstraints(maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(cs, ruleCount),
            Flexible(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.topCenter,
                    children: [...previousChildren, ?currentChild],
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(
                      _tab == 0 ? 'danmaku-tab-general' : 'danmaku-tab-rules',
                    ),
                    child: _tab == 0 ? _buildGeneralTab(cs) : _buildRulesTab(cs),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ColorScheme cs, int ruleCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Colors.white.withValues(alpha: 0.06),
            width: 1,
          ),
        ),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (_) {},
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: BiliSegmentedControl<int>(
                  values: const [0, 1],
                  selected: _tab,
                  label: (value) =>
                      value == 0 ? '常规设置' : '屏蔽规则 ($ruleCount)',
                  onSelected: (value) => setState(() => _tab = value),
                  scrollable: false,
                  borderless: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 28,
              height: 28,
              child: IconButton(
                key: const Key('danmaku-settings-close'),
                onPressed: widget.onClose,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                tooltip: '关闭弹幕设置',
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGeneralTab(ColorScheme cs) {
    final session = widget.session;
    final option = session.danmakuOption;
    // The tab is designed to fit ~280px, so no scrollbar should ever appear;
    // the scroll view is only a safety net for unusually short players.
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: NotificationListener<ScrollNotification>(
        onNotification: (_) => true,
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Row(
              children: [
                _SectionLabel('不透明度', cs: cs),
                const Spacer(),
                Text(
                  '${(option.opacity * 100).round()}%',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            KiramiDanmakuSlider(
              value: option.opacity.clamp(0.05, 1),
              min: 0.05,
              max: 1,
              onChanged: (value) =>
                  session.updateDanmakuOption(option.copyWith(opacity: value)),
            ),
            const SizedBox(height: 10),
            _ControlRow(
              cs: cs,
              label: '显示区域',
              child: BiliSegmentedControl<double>(
                scrollable: false,
                borderless: true,
                values: const [0.25, 0.5, 1],
                selected: option.area,
                label: (value) => switch (value) {
                  0.25 => '1/4',
                  0.5 => '半屏',
                  _ => '全屏',
                },
                onSelected: (value) =>
                    session.updateDanmakuOption(option.copyWith(area: value)),
              ),
            ),
            const SizedBox(height: 10),
            _ControlRow(
              cs: cs,
              label: '防挡字幕',
              child: BiliSwitch(
                key: const Key('danmaku-safe-area'),
                width: 40,
                height: 22,
                value: option.safeArea,
                onChanged: (value) => session.updateDanmakuOption(
                  option.copyWith(safeArea: value),
                ),
              ),
            ),
            const SizedBox(height: 10),
            ListenableBuilder(
              listenable: session,
              builder: (context, _) {
                final maskEnabled = session.danmakuSmartMask;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListenableBuilder(
                      listenable: session.danmakuMask,
                      builder: (context, _) {
                        final status = session.danmakuMask.status;
                        final statusColor = switch (status) {
                          DanmakuMaskStatus.active => cs.primary,
                          DanmakuMaskStatus.error => cs.error,
                          _ => cs.onSurfaceVariant.withValues(alpha: 0.72),
                        };
                        return Row(
                          key: const Key('danmaku-smart-mask-row'),
                          children: [
                            _SectionLabel('智能防挡弹幕', cs: cs),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                status.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            BiliSwitch(
                              key: const Key('danmaku-smart-mask'),
                              width: 40,
                              height: 22,
                              value: maskEnabled,
                              onChanged: session.setDanmakuSmartMask,
                            ),
                          ],
                        );
                      },
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 150),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 150),
                        curve: Curves.easeOutCubic,
                        opacity: maskEnabled ? 1 : 0,
                        child: maskEnabled
                            ? Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: _MaskFeatherSubRow(
                                  cs: cs,
                                  value: session.danmakuSmartMaskFeather,
                                  onChanged: session.setDanmakuSmartMaskFeather,
                                ),
                              )
                            : const SizedBox(
                                width: double.infinity,
                                height: 0,
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            _ControlRow(
              cs: cs,
              label: '合并重复弹幕',
              child: BiliSwitch(
                key: const Key('danmaku-merge-duplicates'),
                width: 40,
                height: 22,
                value: session.mergeDuplicateDanmaku,
                onChanged: session.setMergeDuplicateDanmaku,
              ),
            ),
            const SizedBox(height: 10),
            _ControlRow(
              cs: cs,
              label: '高性能模式',
              child: BiliSwitch(
                key: const Key('danmaku-performance-mode'),
                width: 40,
                height: 22,
                value: session.danmakuPerformanceMode,
                onChanged: session.setDanmakuPerformanceMode,
              ),
            ),
            const SizedBox(height: 10),
            _ControlRow(
              cs: cs,
              label: '弹幕字号',
              child: BiliSegmentedControl<double>(
                scrollable: false,
                borderless: true,
                values: kDanmakuFontTiers,
                selected: option.fontSize,
                label: (value) => switch (value) {
                  kDanmakuFontSmall => '小',
                  kDanmakuFontLarge => '大',
                  _ => '标准',
                },
                onSelected: (value) => session.updateDanmakuOption(
                  option.copyWith(
                    fontSize: value,
                    strokeWidth: danmakuStrokeWidthForFontSize(value),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(height: 1, color: Colors.white.withValues(alpha: 0.06)),
            const SizedBox(height: 12),
            _ControlRow(
              cs: cs,
              label: '发送模式',
              child: BiliSegmentedControl<DanmakuCommentMode>(
                scrollable: false,
                borderless: true,
                values: DanmakuCommentMode.values,
                selected: session.sendMode,
                label: (value) => switch (value) {
                  DanmakuCommentMode.scroll => '滚动',
                  DanmakuCommentMode.top => '顶部',
                  DanmakuCommentMode.bottom => '底部',
                },
                onSelected: session.setSendMode,
              ),
            ),
            const SizedBox(height: 12),
            _ControlRow(
              cs: cs,
              label: '弹幕颜色',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < _colors.length; index++) ...[
                    if (index > 0) const SizedBox(width: 6),
                    _ColorDot(
                      color: _colors[index],
                      selected: session.sendColor == _colors[index],
                      onTap: () => session.setSendColor(_colors[index]),
                    ),
                  ],
                ],
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }

  Widget _buildRulesTab(ColorScheme cs) {
    final rules = _rulesFor(widget.session.filter);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
          child: Row(
            children: [
              BiliSegmentedControl<DanmakuFilterRuleType>(
                scrollable: false,
                borderless: true,
                values: DanmakuFilterRuleType.values,
                selected: _filterType,
                label: (value) => switch (value) {
                  DanmakuFilterRuleType.text => '文本',
                  DanmakuFilterRuleType.regex => '正则',
                  DanmakuFilterRuleType.user => '用户',
                },
                onSelected: (value) => setState(() {
                  _filterType = value;
                  _filterError = null;
                }),
              ),
              const Spacer(),
              _SyncButton(
                rotation: _syncRotation,
                busy: _syncing,
                onPressed: _sync,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: Row(
            children: [
              Expanded(
                child: BiliTextField(
                  fieldKey: const Key('filter-input'),
                  controller: _filterController,
                  hintText: switch (_filterType) {
                    DanmakuFilterRuleType.text => '输入屏蔽词',
                    DanmakuFilterRuleType.regex => '输入正则表达式',
                    DanmakuFilterRuleType.user => '输入 UID Hash',
                  },
                  height: 32,
                  fontSize: 12,
                  borderRadius: BorderRadius.circular(8),
                  fillColor: cs.surfaceContainerHigh,
                  borderColor: _filterError == null
                      ? cs.outlineVariant
                      : cs.error,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  onSubmitted: (_) => _addRule(),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 32,
                height: 32,
                child: IconButton.filled(
                  key: const Key('filter-add'),
                  onPressed: _addRule,
                  padding: EdgeInsets.zero,
                  tooltip: '添加屏蔽规则',
                  icon: const Icon(Icons.add_rounded, size: 16),
                ),
              ),
            ],
          ),
        ),
        if (_filterError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Text(
              _filterError!,
              style: TextStyle(fontSize: 10, color: cs.error),
            ),
          ),
        if (_syncError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Text(
              _syncError!,
              style: TextStyle(fontSize: 10, color: cs.error),
            ),
          ),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 120, maxHeight: 220),
              child: rules.isEmpty
                  ? Center(
                      child: Text(
                        '暂无屏蔽规则',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                      ),
                    )
                  : RawScrollbar(
                      controller: _tagScrollCtrl,
                      thumbVisibility: true,
                      thickness: 4,
                      radius: const Radius.circular(2),
                      thumbColor: Colors.white.withValues(alpha: 0.22),
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (_) => true,
                        child: SingleChildScrollView(
                          controller: _tagScrollCtrl,
                          physics: const ClampingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          padding: const EdgeInsets.only(
                            right: 12,
                            top: 2,
                            bottom: 4,
                          ),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final rule in rules)
                                _FilterTag(
                                  label: rule,
                                  onRemove: () => _removeRule(rule),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {required this.cs});

  final String text;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: cs.onSurface,
    ),
  );
}

class _MaskFeatherSubRow extends StatelessWidget {
  const _MaskFeatherSubRow({
    required this.cs,
    required this.value,
    required this.onChanged,
  });

  final ColorScheme cs;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Row(
        key: const Key('danmaku-smart-mask-feather-row'),
        children: [
          Container(
            key: const Key('danmaku-smart-mask-feather-guide'),
            width: 2,
            height: 18,
            decoration: BoxDecoration(
              color: cs.outlineVariant.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(1),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '边缘羽化',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
          ),
          BiliSwitch(
            key: const Key('danmaku-smart-mask-feather'),
            width: 35,
            height: 19,
            value: value,
            onChanged: onChanged,
            semanticLabel: '边缘羽化',
          ),
        ],
      ),
    );
  }
}

class _ControlRow extends StatelessWidget {
  const _ControlRow({
    required this.cs,
    required this.label,
    required this.child,
  });

  final ColorScheme cs;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      _SectionLabel(label, cs: cs),
      const Spacer(),
      child,
    ],
  );
}

class _ColorDot extends StatefulWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ColorDot> createState() => _ColorDotState();
}

class _ColorDotState extends State<_ColorDot> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            border: Border.all(
              color: widget.selected
                  ? cs.primary
                  : _hover
                  ? cs.onSurfaceVariant
                  : cs.outlineVariant,
              width: widget.selected ? 2 : 1,
            ),
          ),
        ),
      ),
    );
  }
}

class _SyncButton extends StatelessWidget {
  const _SyncButton({
    required this.rotation,
    required this.busy,
    required this.onPressed,
  });

  final Animation<double> rotation;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: busy ? null : onPressed,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RotationTransition(
                turns: rotation,
                child: Icon(
                  Icons.sync_rounded,
                  size: 13,
                  color: busy ? cs.onSurfaceVariant : cs.onSurface,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '同步账户',
                style: TextStyle(
                  fontSize: 10.5,
                  color: busy ? cs.onSurfaceVariant : cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterTag extends StatefulWidget {
  const _FilterTag({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  State<_FilterTag> createState() => _FilterTagState();
}

class _FilterTagState extends State<_FilterTag> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        height: 24,
        padding: const EdgeInsets.fromLTRB(8, 0, 5, 0),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Tooltip(
                message: widget.label,
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: cs.onSurface),
                ),
              ),
            ),
            const SizedBox(width: 4),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: ValueKey('filter-remove-${widget.label}'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.onRemove,
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: _hover ? cs.error : cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
