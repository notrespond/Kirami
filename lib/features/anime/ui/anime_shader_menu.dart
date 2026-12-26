import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';

import '../../../core/player/shader_service.dart';
import '../../../core/widgets/matte_popover.dart';
import '../../../ui/widgets/shader_menu_parts.dart';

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

  static const double menuWidth = 248;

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

  static const _options = <(UpscaleProfile, String, String?)>[
    (UpscaleProfile.anime4k, 'Anime4K', '动漫'),
    (UpscaleProfile.videoFsr, 'FSR + CAS', '锐化'),
    (UpscaleProfile.off, '关闭', null),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    final selectedProfile = enabled ? profile : UpscaleProfile.off;
    final isOff = !enabled;
    final showExtension = !isOff;
    return Container(
      width: menuWidth,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.32),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: PixelSnappedHeight(
          devicePixelRatio: dpr,
          child: Padding(
            padding: EdgeInsets.all(snap(6.0)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _options.length; i++) ...[
                  if (i > 0) SizedBox(height: snap(2)),
                  ShaderOptionRow(
                    key: ValueKey('anime-shader-option-${_options[i].$1.name}'),
                    name: _options[i].$2,
                    hint: _options[i].$3,
                    showLast:
                        isOff &&
                        profile != UpscaleProfile.off &&
                        profile == _options[i].$1,
                    selected: selectedProfile == _options[i].$1,
                    onTap: () {
                      if (_options[i].$1 == UpscaleProfile.off) {
                        onOff();
                      } else {
                        onProfile(_options[i].$1);
                      }
                    },
                  ),
                ],
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  clipBehavior: Clip.hardEdge,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    opacity: showExtension ? 1 : 0,
                    child: showExtension
                        ? Column(
                            key: const ValueKey('anime-shader-extension'),
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  snap(6),
                                  snap(5),
                                  snap(6),
                                  snap(5),
                                ),
                                child: Container(
                                  height: snap(1),
                                  color: cs.onSurface.withValues(alpha: 0.06),
                                ),
                              ),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: snap(12),
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      '档位',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    const Spacer(),
                                    ShaderTierControl(
                                      selected: tier,
                                      onSelected: onTier,
                                    ),
                                  ],
                                ),
                              ),
                              if (onForce != null) ...[
                                SizedBox(height: snap(6)),
                                ShaderForceUpscaleRow(
                                  switchKey: const Key(
                                    'anime-force-upscale-switch',
                                  ),
                                  value: forceUpscale,
                                  onChanged: onForce!,
                                ),
                              ],
                              SizedBox(height: snap(4)),
                            ],
                          )
                        : const SizedBox(width: double.infinity, height: 0),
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
