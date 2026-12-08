import 'package:flutter/material.dart';

import '../../../ui/widgets/pili_settings_button.dart';
import 'kirami_handwriting_logo.dart';

const _accentPink = Color(0xFFFB7299);
const _accentBlue = Color(0xFF9EB8FF);

/// Kirami brand hero for the About tab.
///
/// The icon/halo/text intro uses one 1350ms controller; [KiramiHandwritingLogo]
/// owns its own controller and writes once on entry. Static PathMetrics plus a
/// single RepaintBoundary keep the idle state free of ticker work.
class PiliAboutHero extends StatefulWidget {
  const PiliAboutHero({
    super.key,
    required this.version,
    required this.outputDriver,
  });

  final String version;
  final String outputDriver;

  @visibleForTesting
  static void resetIntroForTests() =>
      _PiliAboutHeroState._hasPlayedIntro = false;

  @override
  State<PiliAboutHero> createState() => _PiliAboutHeroState();
}

class _PiliAboutHeroState extends State<PiliAboutHero>
    with SingleTickerProviderStateMixin {
  static bool _hasPlayedIntro = false;

  late final AnimationController _controller;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    );
    if (_hasPlayedIntro) _controller.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced || _hasPlayedIntro) {
      _hasPlayedIntro = true;
      _controller.value = 1;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _hasPlayedIntro = true;
      _controller.forward(from: 0);
    });
  }

  void _replay() {
    if (_controller.isAnimating) return;
    _hasPlayedIntro = true;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final card = dark ? const Color(0xFF202026) : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    final divider = dark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.black.withValues(alpha: 0.05);
    final subtitle = dark ? const Color(0xFF9E9EA8) : cs.onSurfaceVariant;
    return Container(
      key: const Key('pili-about-hero'),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
        gradient: RadialGradient(
          center: const Alignment(-0.85, -1.1),
          radius: 1.2,
          colors: [
            _accentPink.withValues(alpha: 0.04),
            _accentBlue.withValues(alpha: 0.04),
            card,
          ],
          stops: const [0, 0.42, 1],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.18 : 0.06),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 560;
          final logo = _buildLogo(dark);
          final info = _buildInfo(cs, subtitle);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (narrow)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [logo, const SizedBox(height: 18), info],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    logo,
                    const SizedBox(width: 20),
                    Expanded(child: info),
                  ],
                ),
              const SizedBox(height: 18),
              Divider(height: 1, thickness: 1, color: divider),
              const SizedBox(height: 12),
              _buildFooter(cs, subtitle),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLogo(bool dark) {
    final logo = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: const Key('pili-about-logo'),
        behavior: HitTestBehavior.opaque,
        onTap: _replay,
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.28 : 0.12),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.asset('assets/images/app_icon.png', fit: BoxFit.cover),
          ),
        ),
      ),
    );
    return RepaintBoundary(
      child: SizedBox(
        width: 96,
        height: 96,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _PiliHaloPainter(
                  animation: _controller,
                  pink: _accentPink,
                  blue: _accentBlue,
                ),
              ),
            ),
            AnimatedBuilder(
              animation: _controller,
              child: logo,
              builder: (context, child) {
                final t = (_controller.value / 0.34).clamp(0.0, 1.0);
                final scale = 0.68 + 0.32 * Curves.easeOutBack.transform(t);
                final opacity = (_controller.value / 0.18).clamp(0.0, 1.0);
                final angle = -0.06 * (1 - Curves.easeOutCubic.transform(t));
                return Opacity(
                  opacity: opacity,
                  child: Transform.rotate(
                    angle: angle,
                    child: Transform.scale(
                      key: const Key('pili-about-logo-scale'),
                      scale: scale,
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfo(ColorScheme cs, Color subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 6,
          children: [
            const KiramiHandwritingLogo(height: 42),
            _fadeSlide(
              child: _VersionPill(version: widget.version, primary: cs.primary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _fadeSlide(
          child: Text(
            '纯净、轻量的桌面端二次元影音客户端',
            key: const Key('pili-about-subtitle'),
            style: TextStyle(fontSize: 13, height: 1.4, color: subtitle),
          ),
        ),
      ],
    );
  }

  Widget _fadeSlide({required Widget child}) {
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, child) {
        final t = ((_controller.value - 0.72) / 0.28).clamp(0.0, 1.0);
        final eased = Curves.easeOutCubic.transform(t);
        return Opacity(
          opacity: eased,
          child: Transform.translate(
            offset: Offset(0, 6 * (1 - eased)),
            child: child,
          ),
        );
      },
    );
  }

  Widget _buildFooter(ColorScheme cs, Color subtitle) {
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Flutter · libmpv · Anime4K · 输出驱动 ${widget.outputDriver}',
          style: TextStyle(fontSize: 11, height: 1.4, color: subtitle),
        ),
        PiliSettingsButton(
          key: const Key('settings-licenses'),
          label: '开源许可',
          icon: Icons.article_outlined,
          variant: PiliSettingsButtonVariant.ghost,
          onPressed: () => showLicensePage(
            context: context,
            applicationName: 'Kirami',
            applicationVersion: 'v${widget.version}',
          ),
        ),
      ],
    );
  }
}

class _VersionPill extends StatelessWidget {
  const _VersionPill({required this.version, required this.primary});

  final String version;
  final Color primary;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('pili-about-version'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: primary.withValues(alpha: 0.35)),
      ),
      child: Text(
        'v$version',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: primary,
        ),
      ),
    );
  }
}

class _PiliHaloPainter extends CustomPainter {
  _PiliHaloPainter({
    required this.animation,
    required this.pink,
    required this.blue,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color pink;
  final Color blue;

  @override
  void paint(Canvas canvas, Size size) {
    final t = (animation.value / 0.34).clamp(0.0, 1.0);
    final eased = Curves.easeOutCubic.transform(t);
    final radius = 32 + 16 * eased;
    final alpha = 0.35 * (1 - eased);
    if (alpha <= 0.001) return;
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    paint.color = pink.withValues(alpha: alpha);
    canvas.drawCircle(center, radius, paint);
    paint.color = blue.withValues(alpha: alpha * 0.8);
    canvas.drawCircle(center, radius + 3, paint);
  }

  @override
  bool shouldRepaint(covariant _PiliHaloPainter oldDelegate) =>
      oldDelegate.pink != pink || oldDelegate.blue != blue;
}
