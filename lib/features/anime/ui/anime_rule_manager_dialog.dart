import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/native_file_dialogs.dart';
import '../../../core/router/kirami_page_transitions.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_popover_menu.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';
import '../../../ui/widgets/content_state.dart';
import '../models/anime_source.dart';
import '../models/anime_source_probe.dart';
import '../state/anime_providers.dart';
import 'anime_source_vector_icon.dart';

Future<void> showAnimeSourceManager(BuildContext context) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭源管理',
      barrierColor: Colors.black.withValues(alpha: 0.42),
      transitionDuration: KiramiDesktopFadeTransitionBuilder.enterDuration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          const _AnimeSourceManagerDialog(),
      transitionBuilder: KiramiDesktopFadeTransitionBuilder.buildRouteTransitions,
    );

/// Snapshot of everything the dialog chrome needs.
///
/// Latency values and the per-row testing flag are deliberately excluded so a
/// single source finishing its speed test cannot rebuild the whole dialog.
class _SourceManagerSnapshot {
  const _SourceManagerSnapshot({
    required this.loading,
    required this.error,
    required this.ids,
    required this.enabledCount,
    required this.syncing,
    required this.cacheOnly,
    required this.lastCheckedAt,
    required this.syncError,
  });

  final bool loading;
  final String? error;
  final List<String> ids;
  final int enabledCount;
  final bool syncing;
  final bool cacheOnly;
  final DateTime? lastCheckedAt;
  final String? syncError;

  int get total => ids.length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SourceManagerSnapshot &&
          other.loading == loading &&
          other.error == error &&
          listEquals(other.ids, ids) &&
          other.enabledCount == enabledCount &&
          other.syncing == syncing &&
          other.cacheOnly == cacheOnly &&
          other.lastCheckedAt == lastCheckedAt &&
          other.syncError == syncError;

  @override
  int get hashCode => Object.hash(
    loading,
    error,
    Object.hashAll(ids),
    enabledCount,
    syncing,
    cacheOnly,
    lastCheckedAt,
    syncError,
  );
}

_SourceManagerSnapshot _snapshotOf(AsyncValue<AnimeSourcesState> async) {
  final state = async.asData?.value;
  return _SourceManagerSnapshot(
    loading: async.isLoading && state == null,
    error: state == null && async.hasError ? '${async.error}' : null,
    ids: state == null
        ? const <String>[]
        : [for (final source in state.sources) source.id],
    enabledCount: state?.enabledCount ?? 0,
    syncing: state?.syncing ?? false,
    cacheOnly: state?.cacheOnly ?? true,
    lastCheckedAt: state?.lastCheckedAt,
    syncError: state?.syncError,
  );
}

class _AnimeSourceManagerDialog extends ConsumerStatefulWidget {
  const _AnimeSourceManagerDialog();

  @override
  ConsumerState<_AnimeSourceManagerDialog> createState() =>
      _AnimeSourceManagerDialogState();
}

class _AnimeSourceManagerDialogState
    extends ConsumerState<_AnimeSourceManagerDialog> {
  AnimeSourcesController? _sourcesController;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sourcesController ??= ref.read(animeSourcesProvider.notifier);
  }

  void _cancelProbeOnExit() {
    final controller = _sourcesController;
    _sourcesController = null;
    controller?.cancelLatencyTest();
  }

  @override
  void dispose() {
    final controller = _sourcesController;
    _sourcesController = null;
    if (controller != null) {
      // Provider mutation is forbidden during dispose. Invalidate the epoch
      // synchronously so late results are dropped right away, then restore
      // the idle state in the next microtask.
      controller.discardLatencyTest();
      scheduleMicrotask(controller.cancelLatencyTest);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final snapshot = ref.watch(animeSourcesProvider.select(_snapshotOf));
    final dialogColor = dark ? const Color(0xFF1B1B1F) : cs.surfaceContainer;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.08)
        : cs.outlineVariant;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancelProbeOnExit();
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            // Even width and capped height keep the panel's origin on whole
            // pixels after centring, so small glyphs stay sharp.
            maxWidth: 560,
            maxHeight: 620,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: dialogColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black54,
                  blurRadius: 32,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _titleBar(context, cs, snapshot),
                _statusBar(context, cs, dark, snapshot),
                Flexible(
                  child: snapshot.error != null
                      ? ContentState(
                          icon: Icons.error_outline_rounded,
                          title: '源读取失败',
                          description: snapshot.error!,
                          action: TextButton.icon(
                            onPressed: () =>
                                ref.invalidate(animeSourcesProvider),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('重试'),
                          ),
                        )
                      : snapshot.loading
                      ? const SizedBox(
                          height: 140,
                          child: Center(
                            child: SizedBox(
                              width: 30,
                              height: 30,
                              child: PiliLoader.animePage(size: 30),
                            ),
                          ),
                        )
                      : snapshot.ids.isEmpty
                      ? const ContentState(
                          icon: Icons.extension_outlined,
                          title: '还没有可用番源',
                          description: '等待云端同步，或导入单条 Kirami 源 JSON。',
                        )
                      : _sourceList(context, snapshot.ids),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar(
    BuildContext context,
    ColorScheme cs,
    _SourceManagerSnapshot snapshot,
  ) {
    final total = snapshot.total;
    final enabled = snapshot.enabledCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
      child: Row(
        children: [
          AnimeSourceVectorIcon(size: 18, color: cs.onSurface),
          const SizedBox(width: 8),
          Text(
            '源管理',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: cs.onSurface.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              total == 0 ? '暂无源' : '$enabled / $total 已启用',
              style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
            ),
          ),
          const Spacer(),
          _CloseButton(onTap: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }

  Widget _statusBar(
    BuildContext context,
    ColorScheme cs,
    bool dark,
    _SourceManagerSnapshot snapshot,
  ) {
    final status = _syncStatus(snapshot, dark);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: status.detail,
              waitDuration: const Duration(milliseconds: 400),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: status.dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      status.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _LatencyTestButton(onTap: () => _testLatency(context)),
          const SizedBox(width: 6),
          _SyncButton(
            syncing: snapshot.syncing,
            onTap: () => _syncNow(context),
          ),
          const SizedBox(width: 6),
          Container(
            width: 1,
            height: 16,
            color: cs.onSurface.withValues(alpha: 0.10),
          ),
          const SizedBox(width: 6),
          _ImportMenu(
            onClipboard: () => _importClipboard(context),
            onFile: () => _importFile(context),
          ),
        ],
      ),
    );
  }

  Widget _sourceList(BuildContext context, List<String> sourceIds) {
    // The list is isolated from the dialog chrome: latency updates repaint
    // individual cards, never the panel containing the header glyphs.
    return RepaintBoundary(
      child: ListView(
        shrinkWrap: true,
        // Reserve the scrollbar gutter up front so the first card never
        // narrows by a few pixels when the scrollbar appears.
        padding: const EdgeInsets.fromLTRB(12, 0, 22, 12),
        children: [
          for (final id in sourceIds)
            Padding(
              key: ValueKey('source-$id'),
              padding: const EdgeInsets.only(bottom: 8),
              child: _SourceCard(
                sourceId: id,
                onToggle: (source, enabled) =>
                    _toggle(context, source, enabled),
                onDelete: (source) => _delete(context, source),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _testLatency(BuildContext context) async {
    try {
      final notifier = ref.read(animeSourcesProvider.notifier);
      final epoch = notifier.probeEpoch;
      await notifier.testLatency();
      if (context.mounted &&
          notifier.probeEpoch == epoch + 1 &&
          ref.read(animeSourcesProvider).asData?.value.testing != true) {
        PiliToast.show(context, '测速完成');
      }
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '测速失败：$error');
    }
  }

  Future<void> _syncNow(BuildContext context) async {
    try {
      final outcome = await ref.read(animeSourcesProvider.notifier).syncNow();
      if (!context.mounted) return;
      if (!outcome.configured) {
        PiliToast.show(context, '未配置云端源地址');
        return;
      }
      if (outcome.updated) {
        PiliToast.show(context, '已更新 ${outcome.count} 个源');
        return;
      }
      PiliToast.show(context, '已是最新');
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '同步失败：$error');
    }
  }

  Future<void> _importClipboard(BuildContext context) async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!context.mounted) return;
      final raw = data?.text?.trim() ?? '';
      if (raw.isEmpty) {
        PiliToast.show(context, '剪贴板中没有文本');
        return;
      }
      await _import(context, raw);
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '读取剪贴板失败：$error');
    }
  }

  Future<void> _importFile(BuildContext context) async {
    try {
      final path = await pickOpenFilePath(
        title: '导入 Kirami 源',
        confirmButtonText: '导入',
        filterLabel: 'Kirami 源',
        extensions: const ['json'],
      );
      if (path == null || path.trim().isEmpty) return;
      final raw = await File(path).readAsString();
      if (raw.length > 1024 * 1024) {
        if (context.mounted) PiliToast.show(context, '源文件超过 1 MB');
        return;
      }
      if (!context.mounted) return;
      await _import(context, raw);
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '读取源文件失败：$error');
    }
  }

  Future<void> _import(BuildContext context, String raw) async {
    try {
      final count = await ref
          .read(animeSourcesProvider.notifier)
          .importFromText(raw);
      if (context.mounted) {
        PiliToast.show(context, count > 0 ? '已导入 $count 个源' : '源已更新');
      }
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '导入失败：$error');
    }
  }

  Future<void> _toggle(
    BuildContext context,
    AnimeSource source,
    bool enabled,
  ) async {
    try {
      await ref
          .read(animeSourcesProvider.notifier)
          .setEnabled(source.id, enabled);
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '保存失败：$error');
    }
  }

  Future<void> _delete(BuildContext context, AnimeSource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除本地源'),
        content: Text('确定删除「${source.name}」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref
          .read(animeSourcesProvider.notifier)
          .removeLocalSource(source.id);
    } catch (error) {
      if (context.mounted) PiliToast.show(context, '删除失败：$error');
    }
  }
}

({String label, String detail, Color dotColor}) _syncStatus(
  _SourceManagerSnapshot snapshot,
  bool dark,
) {
  final green = dark ? const Color(0xFF7BCF9B) : const Color(0xFF2E7D5B);
  final amber = dark ? const Color(0xFFE8C46A) : const Color(0xFF9A6B00);
  final gray = dark ? const Color(0xFF6B6B74) : const Color(0xFF8A94A6);
  if (snapshot.loading) {
    return (label: '尚未同步', detail: '源列表尚未加载', dotColor: gray);
  }
  if (snapshot.syncing) {
    return (label: '正在同步…', detail: '正在检查云端源列表', dotColor: amber);
  }
  final checkedAt = snapshot.lastCheckedAt;
  if (checkedAt == null) {
    return (label: '尚未同步', detail: '尚未同步云端源列表', dotColor: gray);
  }
  final time = _formatTime(checkedAt);
  if (snapshot.cacheOnly) {
    return (
      label: '离线缓存 · $time',
      detail: _syncDetail(snapshot),
      dotColor: amber,
    );
  }
  return (label: '已同步 $time', detail: _syncDetail(snapshot), dotColor: green);
}

String _syncDetail(_SourceManagerSnapshot snapshot) {
  final lines = <String>[];
  final checkedAt = snapshot.lastCheckedAt;
  if (checkedAt != null) lines.add('上次检查：${_formatDate(checkedAt)}');
  lines.add('生效 ${snapshot.enabledCount} / ${snapshot.total} 个源');
  if (snapshot.cacheOnly) lines.add('当前展示的是本地缓存');
  final error = snapshot.syncError?.trim() ?? '';
  if (error.isNotEmpty) lines.add('同步错误：$error');
  return lines.join('\n');
}

String _formatTime(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';

String _formatDate(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')} ${_formatTime(value)}';

class _CloseButton extends StatefulWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CloseButton> createState() => _CloseButtonState();
}

class _CloseButtonState extends State<_CloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: '关闭',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? cs.onSurface.withValues(alpha: 0.08)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.close_rounded,
              size: 17,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _LatencyTestButton extends ConsumerWidget {
  const _LatencyTestButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      animeSourcesProvider.select((async) {
        final state = async.asData?.value;
        return (
          testing: state?.testing ?? false,
          enabled: (state?.enabledCount ?? 0) > 0,
          completed: state?.probeCompleted ?? 0,
          total: state?.probeTotal ?? 0,
        );
      }),
    );
    return _TestButton(
      testing: data.testing,
      enabled: data.enabled,
      completed: data.completed,
      total: data.total,
      onTap: onTap,
    );
  }
}

class _TestButton extends StatelessWidget {
  const _TestButton({
    required this.testing,
    required this.enabled,
    required this.completed,
    required this.total,
    required this.onTap,
  });

  final bool testing;
  final bool enabled;
  final int completed;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: enabled ? onTap : null,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(
          color: enabled
              ? cs.onSurface.withValues(alpha: 0.14)
              : cs.onSurface.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (testing)
            const SizedBox(width: 12, height: 12, child: PiliLoader.micro())
          else
            Icon(
              Icons.speed_rounded,
              size: 14,
              color: enabled ? cs.onSurface : cs.onSurfaceVariant,
            ),
          const SizedBox(width: 4),
          Text(
            testing ? '测速中' : '测速',
            style: TextStyle(
              fontSize: 11,
              color: enabled ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
          if (testing && total > 0) ...[
            const SizedBox(width: 4),
            Text(
              '$completed/$total',
              key: const Key('source-probe-progress'),
              style: TextStyle(
                fontSize: 10.5,
                color: cs.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.syncing, required this.onTap});

  final bool syncing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: syncing ? null : onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        backgroundColor: cs.primary.withValues(alpha: syncing ? 0.08 : 0.16),
        disabledBackgroundColor: cs.primary.withValues(alpha: 0.08),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (syncing)
            SizedBox(width: 12, height: 12, child: PiliLoader.micro())
          else
            Icon(Icons.sync_rounded, size: 14, color: cs.primary),
          const SizedBox(width: 4),
          Text(
            '立即同步',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: syncing ? cs.onSurfaceVariant : cs.primary,
            ),
          ),
        ],
      ),
    );
  }
}

enum _ImportAction { clipboard, file }

class _ImportMenu extends StatelessWidget {
  const _ImportMenu({required this.onClipboard, required this.onFile});

  final VoidCallback onClipboard;
  final VoidCallback onFile;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PiliPopoverMenu<_ImportAction>(
      tooltip: '导入源',
      width: 190,
      onSelected: (action) {
        switch (action) {
          case _ImportAction.clipboard:
            onClipboard();
            break;
          case _ImportAction.file:
            onFile();
            break;
        }
      },
      items: const [
        PiliPopoverMenuItem(
          value: _ImportAction.clipboard,
          label: '从剪贴板导入',
          icon: Icons.content_paste_rounded,
        ),
        PiliPopoverMenuItem(
          value: _ImportAction.file,
          label: '导入本地 JSON',
          icon: Icons.file_open_outlined,
        ),
      ],
      triggerBuilder: (context, open) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.file_download_outlined, size: 14, color: cs.onSurface),
            const SizedBox(width: 4),
            Text('导入', style: TextStyle(fontSize: 11, color: cs.onSurface)),
            const SizedBox(width: 1),
            AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              child: Icon(
                Icons.expand_more_rounded,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceCard extends ConsumerStatefulWidget {
  const _SourceCard({
    required this.sourceId,
    required this.onToggle,
    required this.onDelete,
  });

  final String sourceId;
  final void Function(AnimeSource source, bool enabled) onToggle;
  final Future<void> Function(AnimeSource source) onDelete;

  @override
  ConsumerState<_SourceCard> createState() => _SourceCardState();
}

class _SourceCardState extends ConsumerState<_SourceCard> {
  bool _hover = false;
  bool _urlHover = false;

  @override
  Widget build(BuildContext context) {
    // Subscribe to this row only. A latency update for another source keeps
    // this widget and its PiliLoader state untouched.
    final data = ref.watch(
      animeSourcesProvider.select((async) {
        final state = async.asData?.value;
        if (state == null) return null;
        AnimeSource? source;
        for (final item in state.sources) {
          if (item.id == widget.sourceId) {
            source = item;
            break;
          }
        }
        if (source == null) return null;
        final enabled = state.isEnabled(source.id);
        return (
          source: source,
          enabled: enabled,
          probe: state.probeStateOf(source.id),
        );
      }),
    );
    if (data == null) return const SizedBox.shrink();
    final source = data.source;
    final enabled = data.enabled;
    final probe = data.probe;
    final testing = probe.isProbing;

    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = dark ? const Color(0xFF222228) : cs.surfaceContainerLow;
    final hoverColor = dark ? const Color(0xFF282830) : cs.surfaceContainerHigh;
    final baseBorder = dark
        ? Colors.white.withValues(alpha: 0.05)
        : cs.outlineVariant;
    final hoverBorder = dark
        ? Colors.white.withValues(alpha: 0.10)
        : cs.outline;
    final address = source.isMaccms ? source.apiUrl : source.baseUrl;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _urlHover = false;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(
          color: _hover ? hoverColor : baseColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _hover ? hoverBorder : baseBorder),
        ),
        child: Opacity(
          opacity: enabled ? 1 : 0.55,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _ProtocolTag(maccms: source.isMaccms),
                        const SizedBox(width: 8),
                        // Fixed slot: idle tag, spinner and latency all occupy
                        // the same 80×22 box, left-aligned right after the
                        // JSON/HTML tag. The width is fixed so removing the old
                        // label cannot collapse the slot and snap the spinner
                        // leftwards. Switching is instant (no cross-fade) so a
                        // spinner and a latency label can never overlap.
                        SizedBox(
                          width: 80,
                          height: 22,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: testing
                                ? const _TinySpinner(
                                    key: ValueKey('source-latency-spinner'),
                                  )
                                : _LatencyTag(
                                    key: ValueKey(
                                      'source-latency-${source.id}',
                                    ),
                                    probe: probe,
                                    isLocalCustom: source.isLocalCustom,
                                  ),
                          ),
                        ),
                      ],
                    ),
                    if (address.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        onEnter: (_) => setState(() => _urlHover = true),
                        onExit: (_) => setState(() => _urlHover = false),
                        child: Tooltip(
                          message: _urlHover ? '复制地址' : address,
                          waitDuration: const Duration(milliseconds: 500),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _copyAddress(context, address),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    _displayAddress(address),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: dark
                                          ? const Color(0xFF7A7A85)
                                          : cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (_urlHover) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.copy_rounded,
                                    size: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _CompactSwitch(
                value: enabled,
                semanticLabel: '启用 ${source.name}',
                onChanged: (value) => widget.onToggle(source, value),
              ),
              if (source.isLocalCustom) ...[
                const SizedBox(width: 2),
                Tooltip(
                  message: '删除本地源',
                  child: IconButton(
                    onPressed: () => widget.onDelete(source),
                    constraints: const BoxConstraints.tightFor(
                      width: 26,
                      height: 26,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _copyAddress(BuildContext context, String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (context.mounted) PiliToast.show(context, '已复制源地址');
  }

  static String _displayAddress(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.host.isEmpty) return raw.trim();
    var value = '${uri.host}${uri.path}';
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (value.length > 52) {
      return '${value.substring(0, 52)}…';
    }
    return value;
  }
}

class _CompactSwitch extends StatelessWidget {
  const _CompactSwitch({
    required this.value,
    required this.semanticLabel,
    required this.onChanged,
  });

  final bool value;
  final String semanticLabel;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final trackOff = dark
        ? const Color(0xFF34343D)
        : cs.onSurface.withValues(alpha: 0.14);
    final knobOff = dark ? const Color(0xFF8E8E96) : cs.surface;
    return Semantics(
      button: true,
      toggled: value,
      label: semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(!value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: 36,
            height: 20,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? cs.primary : trackOff,
              borderRadius: BorderRadius.circular(10),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: value ? Colors.white : knobOff,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProtocolTag extends StatelessWidget {
  const _ProtocolTag({required this.maccms});

  final bool maccms;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tone = maccms
        ? (dark ? const Color(0xFF8FD3E8) : const Color(0xFF2B6C80))
        : cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: maccms
            ? tone.withValues(alpha: 0.14)
            : cs.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        maccms ? 'JSON' : 'HTML',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.3,
          color: tone,
        ),
      ),
    );
  }
}

class _TinySpinner extends StatelessWidget {
  const _TinySpinner({super.key});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '测速中…',
      child: const SizedBox(width: 12, height: 12, child: PiliLoader.micro()),
    );
  }
}

class _LatencyTag extends StatelessWidget {
  const _LatencyTag({
    super.key,
    required this.probe,
    required this.isLocalCustom,
  });

  final AnimeSourceProbeState probe;
  final bool isLocalCustom;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (probe is AnimeSourceProbeIdle) {
      return _SourceTag(
        label: isLocalCustom ? '本地' : '未测速',
        foreground: cs.onSurfaceVariant,
        background: cs.onSurface.withValues(alpha: 0.06),
      );
    }
    if (probe is AnimeSourceProbeFailed) {
      final tone = dark ? const Color(0xFFD98A8A) : const Color(0xFFB45454);
      final tag = _SourceTag(
        label: formatAnimeProbeLabel(probe),
        foreground: tone,
        background: tone.withValues(alpha: 0.14),
      );
      if (probe.probeDetail.isEmpty) return tag;
      return Tooltip(
        message: probe.probeDetail,
        waitDuration: const Duration(milliseconds: 300),
        child: tag,
      );
    }
    if (probe is AnimeSourceProbeProbing) {
      return const _TinySpinner();
    }
    final latency = (probe as AnimeSourceProbeReachable).latencyMs;
    final tone = latency < 300
        ? (dark ? const Color(0xFF7BCF9B) : const Color(0xFF2E7D5B))
        : latency <= 800
        ? (dark ? const Color(0xFFE8C46A) : const Color(0xFF9A6B00))
        : (dark ? const Color(0xFFE0A070) : const Color(0xFFB4652E));
    return _SourceTag(
      label: '${latency}ms',
      foreground: tone,
      background: tone.withValues(alpha: 0.14),
      dotColor: tone,
    );
  }
}

class _SourceTag extends StatelessWidget {
  const _SourceTag({
    required this.label,
    required this.foreground,
    required this.background,
    this.dotColor,
  });

  final String label;
  final Color foreground;
  final Color background;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 9,
              color: foreground,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
