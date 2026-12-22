import 'package:flutter/material.dart';

import '../../../core/player/audio_loudness_normalizer.dart';
import '../../../ui/widgets/bili_segmented_control.dart';
import '../../../ui/widgets/bili_switch.dart';

/// Compact audio normalization popover for the anime/PGC player control bar.
class AnimeAudioMenu extends StatelessWidget {
  const AnimeAudioMenu({
    super.key,
    required this.enabled,
    required this.target,
    required this.statusLabel,
    required this.onEnabledChanged,
    required this.onTargetChanged,
    required this.onClose,
  });

  final bool enabled;
  final AudioNormalizationTarget target;
  final String statusLabel;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<AudioNormalizationTarget> onTargetChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = enabled && statusLabel != '滤镜不可用';
    return Container(
      key: const Key('anime-audio-menu'),
      width: 236,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B1F),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 2, 6),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '自动音量均衡',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF8E8E96),
                    ),
                  ),
                ),
                SizedBox(
                  width: 24,
                  height: 24,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 14,
                    tooltip: '关闭',
                    onPressed: onClose,
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Color(0xFF8E8E96),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '启用动态响度处理',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFFF4F4F6),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        statusLabel,
                        key: const Key('anime-audio-status'),
                        style: TextStyle(
                          fontSize: 10,
                          color: active ? cs.primary : const Color(0xFF8E8E96),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                BiliSwitch(
                  key: const Key('anime-audio-switch'),
                  width: 36,
                  height: 20,
                  value: enabled,
                  onChanged: onEnabledChanged,
                ),
              ],
            ),
          ),
          if (enabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
              child: Row(
                children: [
                  const Text(
                    '均衡目标',
                    style: TextStyle(fontSize: 11, color: Color(0xFF8E8E96)),
                  ),
                  const Spacer(),
                  BiliSegmentedControl<AudioNormalizationTarget>(
                    values: AudioNormalizationTarget.values,
                    selected: target,
                    label: (value) => value.shortLabel,
                    scrollable: false,
                    onSelected: onTargetChanged,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
