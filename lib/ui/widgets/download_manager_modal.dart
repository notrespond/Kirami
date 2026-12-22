import 'dart:async';
import 'dart:io';

import 'package:bilipure/core/platform/native_file_dialogs.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/core/widgets/pili_text_context_menu.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/download_task.dart';
import '../../providers/download_provider.dart';
import 'm3e_controls.dart';

Future<void> showDownloadManager(BuildContext context) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.44),
  builder: (context) => const _DownloadManagerDialog(),
);

class _DownloadManagerDialog extends ConsumerWidget {
  const _DownloadManagerDialog();

  Future<void> _pickDirectory(
    BuildContext context,
    WidgetRef ref,
    String currentDirectory,
  ) async {
    final selected = await pickDirectoryPath(
      title: '选择下载目录',
      initialDirectory: currentDirectory.isEmpty ? null : currentDirectory,
      confirmButtonText: '选择下载目录',
    );
    if (selected == null || selected.trim().isEmpty) return;
    try {
      await ref.read(downloadProvider.notifier).setCustomDirectory(selected);
      if (context.mounted) {
        PiliToast.show(context, '下载目录已更新');
      }
    } catch (error) {
      if (context.mounted) {
        PiliToast.show(
          context,
          '所选目录不可写：$error',
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  Future<void> _openDirectory(BuildContext context, String rawPath) async {
    final path = rawPath.trim();
    if (path.isEmpty) return;
    try {
      final dir = Directory(path);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      if (!kIsWeb && Platform.isWindows) {
        await Process.start('explorer', [dir.path]);
      }
    } catch (error) {
      if (context.mounted) {
        PiliToast.show(
          context,
          '打开目录失败：$error',
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  Future<void> _resetDirectory(BuildContext context, WidgetRef ref) async {
    await ref.read(downloadProvider.notifier).resetDirectory();
    if (context.mounted) {
      PiliToast.show(context, '已恢复默认下载目录');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadProvider);
    final cs = Theme.of(context).colorScheme;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Container(
          key: const Key('download-manager'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.download_rounded,
                      size: 18,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '离线缓存管理',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        if (state.loaded)
                          Text(
                            state.tasks.isEmpty
                                ? '暂无离线任务'
                                : '共 ${state.tasks.length} 个任务 · 已完成 ${state.completedCount}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (state.completedCount > 0) ...[
                    _M3eActionPill(
                      key: const Key('download-clear-completed-btn'),
                      label: '清空已完成',
                      icon: Icons.cleaning_services_rounded,
                      onTap: () {
                        unawaited(
                          ref.read(downloadProvider.notifier).clearCompleted(),
                        );
                        PiliToast.show(context, '已清空已完成记录（已下载视频保留）');
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  M3eDialogCloseButton(
                    key: const Key('download-manager-close-btn'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (!state.loaded)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: PiliLoader.page(size: 30)),
                )
              else if (state.tasks.isEmpty)
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Icon(
                          Icons.cloud_download_outlined,
                          size: 24,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '暂无离线任务',
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '在播放页点击「缓存」，或在视频详情中开始下载。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 440),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: state.tasks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final task = state.tasks[index];
                      return _DownloadRow(
                        task: task,
                        speedBytesPerSec: state.speedFor(task.id),
                        borderRadius: m3eGroupedRadius(
                          index,
                          state.tasks.length,
                        ),
                        onPause: () => unawaited(
                          ref.read(downloadProvider.notifier).pause(task.id),
                        ),
                        onResume: () => unawaited(
                          ref.read(downloadProvider.notifier).resume(task.id),
                        ),
                        onRemove: () => ref
                            .read(downloadProvider.notifier)
                            .remove(task.id),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              _DownloadDirectoryCard(
                directory: state.directory,
                isCustom: state.isCustomDirectory,
                onPick: () =>
                    unawaited(_pickDirectory(context, ref, state.directory)),
                onOpen: () =>
                    unawaited(_openDirectory(context, state.directory)),
                onReset: () => unawaited(_resetDirectory(context, ref)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadDirectoryCard extends StatelessWidget {
  const _DownloadDirectoryCard({
    required this.directory,
    required this.isCustom,
    required this.onPick,
    required this.onOpen,
    required this.onReset,
  });

  final String directory;
  final bool isCustom;
  final VoidCallback onPick;
  final VoidCallback onOpen;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final resolvedText = directory.isEmpty ? '正在解析默认路径…' : directory;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '下载位置',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isCustom
                      ? cs.primaryContainer
                      : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  isCustom ? '自定义' : '默认',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: isCustom
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: resolvedText,
            child: SelectableText(
              resolvedText,
              maxLines: 2,
              contextMenuBuilder: buildPiliEditableContextMenu,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 11.5,
                height: 1.4,
                fontFamily: 'Consolas',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _M3eActionPill(
                key: const Key('download-dir-change-btn'),
                label: '更改目录',
                icon: Icons.folder_open_rounded,
                tonalPrimary: true,
                onTap: onPick,
              ),
              if (directory.isNotEmpty)
                _M3eActionPill(
                  key: const Key('download-dir-open-btn'),
                  label: '打开文件夹',
                  icon: Icons.launch_rounded,
                  onTap: onOpen,
                ),
              if (isCustom)
                _M3eActionPill(
                  key: const Key('download-dir-reset-btn'),
                  label: '恢复默认',
                  icon: Icons.restart_alt_rounded,
                  onTap: onReset,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({
    required this.task,
    required this.speedBytesPerSec,
    required this.borderRadius,
    required this.onPause,
    required this.onResume,
    required this.onRemove,
  });

  final DownloadTask task;
  final int speedBytesPerSec;
  final BorderRadius borderRadius;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final completed = task.status == DownloadStatus.completed;
    final failed = task.status == DownloadStatus.failed;
    final paused = task.status == DownloadStatus.paused;
    final active =
        task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.queued;
    final statusText = switch (task.status) {
      DownloadStatus.queued => '等待中',
      DownloadStatus.downloading => '下载中',
      DownloadStatus.paused => '已暂停',
      DownloadStatus.completed => '已完成',
      DownloadStatus.failed => '失败',
    };
    final statusBg = completed
        ? cs.secondaryContainer
        : failed
        ? cs.errorContainer
        : paused
        ? cs.surfaceContainerHighest
        : cs.primaryContainer;
    final statusFg = completed
        ? cs.onSecondaryContainer
        : failed
        ? cs.onErrorContainer
        : paused
        ? cs.onSurfaceVariant
        : cs.onPrimaryContainer;
    final percent = (task.progress * 100).round();

    final speedText =
        task.status == DownloadStatus.downloading && speedBytesPerSec > 0
        ? formatDownloadSpeed(speedBytesPerSec)
        : '';
    final targetProgress = (completed ? 1.0 : task.progress).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: borderRadius,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        statusText,
                        style: TextStyle(
                          color: statusFg,
                          fontSize: 10.5,
                          height: 1,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  speedText.isEmpty
                      ? '${task.qualityLabel} · ${task.codec}  '
                            '${task.sizeText} · $percent%'
                      : '${task.qualityLabel} · ${task.codec}  '
                            '${task.sizeText} · $speedText · $percent%',
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (failed && task.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      task.error!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: cs.error, fontSize: 11),
                    ),
                  ),
                const SizedBox(height: 7),
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: targetProgress),
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, _) => ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: value,
                      minHeight: 4,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: cs.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active)
                _RowIconButton(
                  buttonKey: Key('download-pause-${task.id}'),
                  icon: Icons.pause_rounded,
                  tooltip: '暂停下载',
                  onPressed: onPause,
                )
              else if (paused || failed)
                _RowIconButton(
                  buttonKey: Key('download-resume-${task.id}'),
                  icon: paused
                      ? Icons.play_arrow_rounded
                      : Icons.refresh_rounded,
                  tooltip: paused ? '继续下载' : '重试下载',
                  onPressed: onResume,
                ),
              _RowIconButton(
                buttonKey: Key('download-remove-${task.id}'),
                icon: Icons.close_rounded,
                tooltip: completed || paused || failed ? '删除任务' : '取消下载',
                onPressed: onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _M3eActionPill extends StatefulWidget {
  const _M3eActionPill({
    super.key,
    required this.label,
    required this.icon,
    this.tonalPrimary = false,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool tonalPrimary;
  final VoidCallback onTap;

  @override
  State<_M3eActionPill> createState() => _M3eActionPillState();
}

class _M3eActionPillState extends State<_M3eActionPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseBg = widget.tonalPrimary
        ? cs.secondaryContainer
        : cs.surfaceContainerHigh;
    final bg = _hovered
        ? Color.alphaBlend(cs.onSurface.withValues(alpha: 0.08), baseBg)
        : baseBg;
    final fg = widget.tonalPrimary
        ? cs.onSecondaryContainer
        : cs.onSurface;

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
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(_hovered ? 10 : 15),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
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

class _RowIconButton extends StatefulWidget {
  const _RowIconButton({
    this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final Key? buttonKey;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_RowIconButton> createState() => _RowIconButtonState();
}

class _RowIconButtonState extends State<_RowIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
          key: widget.buttonKey,
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hovered ? cs.surfaceContainerHigh : Colors.transparent,
              borderRadius: BorderRadius.circular(_hovered ? 9 : 15),
            ),
            child: Icon(
              widget.icon,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
