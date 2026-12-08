import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';

import '../../../core/player/shader_service.dart';
import '../../../ui/widgets/bili_switch.dart';

/// Compact label for the anime player's Anime4K-only control.
String animeShaderShortLabel({
  required bool enabled,
  required ShaderTier tier,
  UpscaleProfile profile = UpscaleProfile.anime4k,
}) {
  if (profile == UpscaleProfile.videoFsr) {
    return enabled ? 'FSR·${tier.label}' : 'FSR + CAS';
  }
  if (!enabled) return 'Anime4K';
  return 'A4K·${tier.label}';
}

class AnimeShaderButton extends StatefulWidget {
  const AnimeShaderButton({
    super.key,
    required this.enabled,
    required this.tier,
    required this.accent,
    required this.onTap,
    this.profile = UpscaleProfile.anime4k,
    this.busy = false,
    this.compact = false,
  });

  final bool enabled;
  final ShaderTier tier;
  final UpscaleProfile profile;
  final Color accent;
  final VoidCallback onTap;
  final bool busy;
  final bool compact;

  @override
  State<AnimeShaderButton> createState() => _AnimeShaderButtonState();
}

class _AnimeShaderButtonState extends State<AnimeShaderButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.compact
        ? (widget.profile == UpscaleProfile.videoFsr
              ? 'FSR'
              : widget.enabled
              ? 'A4K'
              : 'Anime4K')
        : animeShaderShortLabel(
            enabled: widget.enabled,
            tier: widget.tier,
            profile: widget.profile,
          );
    final enabledBackground = Color.alphaBlend(
      widget.accent.withValues(alpha: 0.16),
      const Color(0xFF1B1B1F),
    );
    final hoverBackground = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.08),
      const Color(0xFF1B1B1F),
    );
    final background = widget.enabled
        ? enabledBackground
        : _hover
        ? hoverBackground
        : Colors.transparent;
    final border = widget.enabled
        ? widget.accent.withValues(alpha: 0.38)
        : Colors.transparent;
    final foreground = widget.enabled
        ? widget.accent
        : _hover
        ? const Color(0xFFF4F4F6)
        : const Color(0xFFB4B4BE);
    return Tooltip(
      message: widget.enabled ? '画质增强：$label' : '画质增强',
      child: MouseRegion(
        cursor: widget.busy
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.busy ? null : widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: 26,
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 6 : 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.busy) ...[
                  SizedBox(width: 11, height: 11, child: PiliLoader.micro()),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AnimeShaderMenu extends StatelessWidget {
  const AnimeShaderMenu({
    super.key,
    required this.enabled,
    required this.profile,
    required this.tier,
    required this.accent,
    required this.onProfile,
    required this.onTier,
    required this.onOff,
    required this.onClose,
    this.forceUpscale = false,
    this.onForce,
    this.busy = false,
  });

  final bool enabled;
  final UpscaleProfile profile;
  final ShaderTier tier;
  final bool forceUpscale;
  final Color accent;
  final ValueChanged<UpscaleProfile> onProfile;
  final ValueChanged<ShaderTier> onTier;
  final VoidCallback onOff;
  final ValueChanged<bool>? onForce;
  final VoidCallback onClose;
  final bool busy;

  static const _profiles = <(UpscaleProfile, String, String)>[
    (UpscaleProfile.anime4k, 'Anime4K 动漫', '动画线稿重建 · 推荐番剧/国创'),
    (UpscaleProfile.videoFsr, 'FSR + CAS', '真人影视锐化 · 电影/电视剧/纪录片'),
  ];

  static const _options = <(ShaderTier?, String, String)>[
    (ShaderTier.ultra, '极致', 'A+A 双重建 · 最清晰，高 GPU 负载'),
    (ShaderTier.balanced, '均衡', '画质与功耗平衡（推荐）'),
    (ShaderTier.fast, '效率', '轻度线稿锐化 · 低负载'),
    (null, '关闭', '原画直出'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 216,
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
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '画质增强',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF8E8E96),
                    ),
                  ),
                ),
                if (busy)
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: PiliLoader.micro(),
                  ),
              ],
            ),
          ),
          for (final option in _profiles)
            _ShaderTierRow(
              title: option.$2,
              description: option.$3,
              selected: enabled && profile == option.$1,
              accent: accent,
              onTap: () {
                onProfile(option.$1);
                onClose();
              },
            ),
          const Divider(height: 10, color: Color(0x1AFFFFFF)),
          for (final option in _options)
            _ShaderTierRow(
              title: option.$2,
              description: option.$3,
              selected: option.$1 == null
                  ? !enabled
                  : enabled && option.$1 == tier,
              accent: accent,
              onTap: () {
                if (option.$1 == null) {
                  onOff();
                } else {
                  onTier(option.$1!);
                }
                onClose();
              },
            ),
          if (onForce != null) ...[
            const Divider(height: 10, color: Color(0x1AFFFFFF)),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '强制超分',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFFE4E4E7),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '忽略视口与帧率限制，强制超采样',
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1.3,
                            color: Color(0xFF8E8E96),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  BiliSwitch(
                    key: const Key('anime-force-upscale-switch'),
                    value: forceUpscale,
                    width: 38,
                    height: 21,
                    onChanged: onForce!,
                  ),
                ],
              ),
            ),
            if (!enabled && forceUpscale)
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 0, 8, 6),
                child: Text(
                  '画质增强开启后生效',
                  style: TextStyle(fontSize: 10, color: Color(0xFF8E8E96)),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ShaderTierRow extends StatefulWidget {
  const _ShaderTierRow({
    required this.title,
    required this.description,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final String description;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_ShaderTierRow> createState() => _ShaderTierRowState();
}

class _ShaderTierRowState extends State<_ShaderTierRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final background = widget.selected
        ? widget.accent.withValues(alpha: 0.16)
        : _hover
        ? const Color(0xFF222228)
        : Colors.transparent;
    final border = widget.selected
        ? widget.accent.withValues(alpha: 0.36)
        : Colors.transparent;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 46,
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: widget.selected
                            ? widget.accent
                            : const Color(0xFFE4E4E7),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      widget.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: Color(0xFF8E8E96),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.selected) ...[
                const SizedBox(width: 4),
                Icon(Icons.check_rounded, size: 16, color: widget.accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
