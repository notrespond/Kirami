import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/webview/in_app_link_policy.dart';
import '../../core/widgets/pili_toast.dart';
import '../../providers/update_provider.dart';
import 'release_notes_view.dart';
import 'update_metrics.dart';

const _cardColor = Color(0xFF1B1B1F);
const _text = Color(0xFFF2F2F7);
const _subText = Color(0xB3F2F2F7);
const _border = Color(0x14FFFFFF);
const _danger = Color(0xFFFF8A9B);

Future<void> showUpdateDialog(BuildContext context) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.46),
  builder: (_) => const UpdateDialog(),
);

class UpdateDialog extends ConsumerStatefulWidget {
  const UpdateDialog({super.key});

  @override
  ConsumerState<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends ConsumerState<UpdateDialog> {
  bool _installing = false;

  void _close() {
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _ignore() async {
    await ref.read(updateProvider.notifier).ignoreCurrentVersion();
    _close();
  }

  void _later() {
    ref.read(updateProvider.notifier).dismiss();
    _close();
  }

  Future<void> _install() async {
    if (_installing) return;
    setState(() => _installing = true);
    await ref.read(updateProvider.notifier).installDownloaded();
    if (mounted) setState(() => _installing = false);
  }

  Future<void> _openDownloadFolder(String path) async {
    if (!Platform.isWindows) return;
    await Process.start('explorer.exe', [
      '/select,',
      path,
    ], mode: ProcessStartMode.detached);
  }

  Future<void> _openManualDownload(String url) async {
    if (url.isEmpty) return;
    try {
      await launchExternalBrowserUrl(url);
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        '无法打开下载页：$error',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateProvider);
    final release = state.release;
    final version = ref.watch(appVersionProvider);
    final cs = Theme.of(context).colorScheme;
    final accent = cs.primary;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
    final busy = _installing || state.installing;
    final downloaded = state.readyToInstall;
    final downloading = state.downloading || state.verifying;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        key: const Key('update-dialog-card'),
        width: 540,
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: _cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.system_update_alt_rounded,
                    size: 19,
                    color: accent,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '软件更新',
                      style: TextStyle(
                        color: _text,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: busy ? null : _close,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: _subText,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, thickness: 1, color: _border),
            if (release == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '当前没有可用的更新信息。',
                  style: TextStyle(color: _subText, fontSize: 12.5),
                ),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          _VersionChip(label: version.display),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(
                              Icons.arrow_forward_rounded,
                              size: 14,
                              color: _subText,
                            ),
                          ),
                          _VersionChip(
                            label: 'v${release.version}',
                            highlight: true,
                            color: accent,
                          ),
                          const Spacer(),
                          if (release.channel == 'preview')
                            _MetaChip(
                              label: '预览版',
                              color: const Color(0xFF67E8F9),
                            ),
                          if (release.mandatory)
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: _MetaChip(label: '重要更新', color: _danger),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        [
                          if (release.date.isNotEmpty) release.date,
                          if (release.buildNumber > 0)
                            'build ${release.buildNumber}',
                        ].join(' · '),
                        style: const TextStyle(
                          color: _subText,
                          fontSize: 10.5,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        '更新内容',
                        style: TextStyle(
                          color: _text,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ReleaseNotesView(release: release),
                      if (downloading) ...[
                        const SizedBox(height: 14),
                        _DownloadProgress(state: state, color: accent),
                      ],
                      if (downloaded) ...[
                        const SizedBox(height: 14),
                        Text(
                          '安装包已下载并通过 SHA-256 校验。',
                          style: TextStyle(
                            color: _subText,
                            fontSize: 11.5,
                            height: 1.5,
                          ),
                        ),
                        if (state.downloadSource.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '来源：${updateSourceLabel(state.downloadSource)}',
                              style: const TextStyle(
                                color: _subText,
                                fontSize: 10,
                              ),
                            ),
                          ),
                      ],
                      if (state.canceled && !downloading) ...[
                        const SizedBox(height: 12),
                        const Text(
                          '下载已取消，临时文件已清理。',
                          style: TextStyle(color: _subText, fontSize: 11),
                        ),
                      ],
                      if (state.error != null && downloaded) ...[
                        const SizedBox(height: 8),
                        Text(
                          state.error!,
                          style: const TextStyle(
                            color: _danger,
                            fontSize: 11,
                            height: 1.45,
                          ),
                        ),
                      ],
                      if (state.error != null && !downloaded) ...[
                        const SizedBox(height: 12),
                        Text(
                          state.error!,
                          style: const TextStyle(
                            color: _danger,
                            fontSize: 11,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            OutlinedButton(
                              key: const Key('update-dialog-retry'),
                              onPressed: busy
                                  ? null
                                  : () => ref
                                        .read(updateProvider.notifier)
                                        .download(),
                              style: _errorButtonStyle,
                              child: const Text('重试'),
                            ),
                            OutlinedButton(
                              key: const Key('update-dialog-fallback'),
                              onPressed: busy || release.fallbackUrl.isEmpty
                                  ? null
                                  : () => ref
                                        .read(updateProvider.notifier)
                                        .download(preferFallback: true),
                              style: _errorButtonStyle,
                              child: const Text('切换备用源'),
                            ),
                            OutlinedButton(
                              key: const Key('update-dialog-manual'),
                              onPressed: release.downloadUrl.isEmpty
                                  ? null
                                  : () => _openManualDownload(
                                      release.downloadUrl,
                                    ),
                              style: _errorButtonStyle,
                              child: const Text('手动下载'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            const Divider(height: 1, thickness: 1, color: _border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(
                children: [
                  TextButton(
                    key: const Key('update-dialog-ignore'),
                    onPressed: busy || downloading || downloaded
                        ? null
                        : _ignore,
                    style: TextButton.styleFrom(
                      foregroundColor: _subText,
                      textStyle: const TextStyle(fontSize: 11.5),
                    ),
                    child: const Text('忽略此版本'),
                  ),
                  const Spacer(),
                  TextButton(
                    key: const Key('update-dialog-later'),
                    onPressed: busy ? null : _later,
                    style: TextButton.styleFrom(
                      foregroundColor: _subText,
                      textStyle: const TextStyle(fontSize: 11.5),
                    ),
                    child: const Text('稍后再说'),
                  ),
                  const SizedBox(width: 6),
                  if (downloading) ...[
                    TextButton(
                      key: const Key('update-dialog-background'),
                      onPressed: _close,
                      style: TextButton.styleFrom(
                        foregroundColor: _subText,
                        textStyle: const TextStyle(fontSize: 11.5),
                      ),
                      child: const Text('后台下载'),
                    ),
                    if (state.downloading)
                      OutlinedButton(
                        key: const Key('update-dialog-cancel'),
                        onPressed: busy
                            ? null
                            : () => ref
                                  .read(updateProvider.notifier)
                                  .cancelDownload(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: accent,
                          side: const BorderSide(color: _border),
                          minimumSize: const Size(0, 34),
                          textStyle: const TextStyle(fontSize: 11.5),
                        ),
                        child: const Text('取消下载'),
                      ),
                  ] else
                    FilledButton(
                      key: const Key('update-dialog-primary'),
                      onPressed: busy
                          ? null
                          : downloaded
                          ? _install
                          : state.upToDate
                          ? null
                          : () => ref.read(updateProvider.notifier).download(),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: _cardColor,
                        disabledBackgroundColor: accent.withValues(alpha: 0.4),
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      child: Text(
                        busy
                            ? '正在退出…'
                            : downloaded
                            ? '立即安装'
                            : state.upToDate
                            ? '已是最新'
                            : state.verifying
                            ? '正在校验…'
                            : '立即更新',
                      ),
                    ),
                  if (downloaded && !busy) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      key: const Key('update-dialog-open-folder'),
                      tooltip: '打开安装包目录',
                      onPressed: () =>
                          _openDownloadFolder(state.downloadedPath!),
                      icon: const Icon(
                        Icons.folder_open_rounded,
                        size: 18,
                        color: _subText,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final _errorButtonStyle = OutlinedButton.styleFrom(
  foregroundColor: _subText,
  side: const BorderSide(color: _border),
  minimumSize: const Size(0, 30),
  padding: const EdgeInsets.symmetric(horizontal: 9),
  textStyle: const TextStyle(fontSize: 10.5),
);

class _DownloadProgress extends StatelessWidget {
  const _DownloadProgress({required this.state, required this.color});

  final UpdateState state;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final verifying = state.verifying;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: state.progress,
            minHeight: 4,
            color: color,
            backgroundColor: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          verifying
              ? '正在校验安装包…'
              : '${(state.progress * 100).toStringAsFixed(0)}% · '
                    '${formatUpdateBytes(state.receivedBytes)} / '
                    '${formatUpdateBytes(state.totalBytes)} · '
                    '${formatUpdateSpeed(state.bytesPerSecond)} · '
                    '${formatUpdateEta(state.etaSeconds)}',
          style: const TextStyle(color: _subText, fontSize: 10.5),
        ),
        if (state.downloadSource.isNotEmpty && !verifying)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '线路：${updateSourceLabel(state.downloadSource)}',
              style: const TextStyle(color: _subText, fontSize: 10),
            ),
          ),
      ],
    );
  }
}

class _VersionChip extends StatelessWidget {
  const _VersionChip({required this.label, this.highlight = false, this.color});

  final String label;
  final bool highlight;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final value = color ?? _subText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: highlight
            ? value.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlight ? value.withValues(alpha: 0.35) : _border,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: highlight ? value : _subText,
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(label, style: TextStyle(color: color, fontSize: 10)),
    );
  }
}
