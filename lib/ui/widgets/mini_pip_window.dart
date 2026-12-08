import 'package:flutter/material.dart';

import '../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../providers/mini_pip_provider.dart';
import '../../providers/preview_playback_provider.dart';

class MiniPipWindow extends ConsumerWidget {
  const MiniPipWindow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(miniPipProvider);
    if (!state.visible) return const SizedBox.shrink();
    final preview = ref.watch(previewPlaybackProvider);
    final bvid = state.bvid!;
    final hasVideo = preview.bvid == bvid && preview.videoController != null;
    final cs = Theme.of(context).colorScheme;
    void close() {
      ref.read(previewPlaybackProvider).stop(bvid, force: true);
      ref.read(miniPipProvider.notifier).close();
    }

    return Container(
      key: const Key('mini-pip-window'),
      width: 320,
      decoration: BoxDecoration(
        color: cs.surfaceContainer.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 30,
            child: Row(
              children: [
                const SizedBox(width: 10),
                Icon(
                  Icons.picture_in_picture_alt_rounded,
                  size: 14,
                  color: cs.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    state.title.isEmpty ? '小窗播放' : state.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurface, fontSize: 10.5),
                  ),
                ),
                InkWell(
                  key: const Key('mini-pip-close'),
                  onTap: close,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                close();
                GoRouter.of(context).go('/player?bvid=$bvid');
              },
              child: ColoredBox(
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasVideo)
                      Video(
                        controller: preview.videoController!,
                        controls: NoVideoControls,
                        fit: BoxFit.cover,
                      )
                    else
                      Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: PiliLoader.video(size: 20),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
