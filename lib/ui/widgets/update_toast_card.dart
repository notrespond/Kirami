import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/update_provider.dart';
import 'update_dialog.dart';
import 'update_metrics.dart';

class UpdateToastCard extends ConsumerWidget {
  const UpdateToastCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateProvider);
    final release = state.release;
    if (release == null || state.dismissed) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final version = ref.watch(appVersionProvider);
    final downloading = state.downloading || state.verifying;
    if (!state.available) return const SizedBox.shrink();
    final summary = release.highlights.isNotEmpty
        ? release.highlights
        : release.notes.take(2).join(' · ');
    return Container(
      key: const Key('update-toast'),
      width: 320,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainer.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.30),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                state.readyToInstall
                    ? Icons.check_circle_outline_rounded
                    : Icons.system_update_alt_rounded,
                size: 19,
                color: cs.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  state.readyToInstall
                      ? '新版本已就绪'
                      : state.verifying
                      ? '正在校验 v${release.version}'
                      : downloading
                      ? '正在下载 v${release.version}'
                      : '发现新版本 v${release.version}',
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              IconButton(
                tooltip: '稍后提醒',
                onPressed: () => ref.read(updateProvider.notifier).dismiss(),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 24,
                  height: 24,
                ),
                icon: const Icon(Icons.close_rounded, size: 15),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${version.display} → v${release.version}',
            style: TextStyle(
              color: cs.primary,
              fontSize: 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (summary.isNotEmpty && !downloading) ...[
            const SizedBox(height: 6),
            Text(
              summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 10.5,
                height: 1.4,
              ),
            ),
          ],
          if (downloading) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: state.progress,
                minHeight: 3,
                color: cs.primary,
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              state.verifying
                  ? '正在校验安装包…'
                  : '${(state.progress * 100).toStringAsFixed(0)}% · '
                        '${formatUpdateSpeed(state.bytesPerSecond)} · '
                        '${formatUpdateEta(state.etaSeconds)}',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10),
            ),
          ],
          if (state.readyToInstall) ...[
            const SizedBox(height: 6),
            Text(
              '安装包已通过 SHA-256 校验，点击重启安装。',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 10.5,
                height: 1.4,
              ),
            ),
          ],
          if (state.error != null && state.available) ...[
            const SizedBox(height: 6),
            Text(
              state.error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.error, fontSize: 10),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton(
                key: const Key('update-toast-later'),
                onPressed: () => ref.read(updateProvider.notifier).dismiss(),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 28),
                  visualDensity: VisualDensity.compact,
                  foregroundColor: cs.onSurfaceVariant,
                ),
                child: const Text('稍后', style: TextStyle(fontSize: 10.5)),
              ),
              const Spacer(),
              if (state.readyToInstall)
                FilledButton(
                  key: const Key('update-toast-install'),
                  onPressed: () =>
                      ref.read(updateProvider.notifier).installDownloaded(),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 28),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('重启安装', style: TextStyle(fontSize: 10.5)),
                )
              else
                FilledButton(
                  key: const Key('update-toast-primary'),
                  onPressed: () => showUpdateDialog(context),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 28),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    downloading ? '查看进度' : '查看更新',
                    style: const TextStyle(fontSize: 10.5),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
