import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/ui/anime_shader_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => MaterialApp(
  theme: AppTheme.build(Brightness.dark),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  test('short labels expose only the Anime4K tiers', () {
    expect(
      animeShaderShortLabel(enabled: false, tier: ShaderTier.balanced),
      'Anime4K',
    );
    expect(
      animeShaderShortLabel(enabled: true, tier: ShaderTier.fast),
      'A4K·效率',
    );
    expect(
      animeShaderShortLabel(enabled: true, tier: ShaderTier.balanced),
      'A4K·均衡',
    );
    expect(
      animeShaderShortLabel(enabled: true, tier: ShaderTier.ultra),
      'A4K·极致',
    );
    expect(
      animeShaderShortLabel(
        enabled: true,
        tier: ShaderTier.balanced,
        profile: UpscaleProfile.videoFsr,
      ),
      'FSR·均衡',
    );
    expect(
      animeShaderShortLabel(
        enabled: false,
        tier: ShaderTier.balanced,
        profile: UpscaleProfile.videoFsr,
      ),
      'FSR + CAS',
    );
  });

  testWidgets('shader button reflects the current tier and tap', (
    tester,
  ) async {
    var tapped = 0;
    await tester.pumpWidget(
      _app(
        AnimeShaderButton(
          enabled: true,
          tier: ShaderTier.balanced,
          accent: const Color(0xFF5BD6C4),
          onTap: () => tapped++,
        ),
      ),
    );
    expect(find.text('A4K·均衡'), findsOneWidget);
    await tester.tap(find.text('A4K·均衡'));
    await tester.pump();
    expect(tapped, 1);

    await tester.pumpWidget(
      _app(
        AnimeShaderButton(
          enabled: false,
          tier: ShaderTier.balanced,
          accent: const Color(0xFF5BD6C4),
          onTap: () {},
          compact: true,
        ),
      ),
    );
    expect(find.text('Anime4K'), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu offers profile and tier options', (tester) async {
    ShaderTier? tier;
    UpscaleProfile? profile;
    var off = false;
    var closed = 0;
    await tester.pumpWidget(
      _app(
        AnimeShaderMenu(
          enabled: true,
          profile: UpscaleProfile.anime4k,
          tier: ShaderTier.balanced,
          accent: const Color(0xFF5BD6C4),
          onProfile: (value) => profile = value,
          onTier: (value) => tier = value,
          onOff: () => off = true,
          onClose: () => closed++,
        ),
      ),
    );

    expect(find.text('画质增强'), findsOneWidget);
    expect(find.text('Anime4K 动漫'), findsOneWidget);
    expect(find.text('FSR + CAS'), findsOneWidget);
    expect(find.text('极致'), findsOneWidget);
    expect(find.text('均衡'), findsOneWidget);
    expect(find.text('效率'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('A+A 双重建 · 最清晰，高 GPU 负载'), findsOneWidget);
    expect(find.text('画质与功耗平衡（推荐）'), findsOneWidget);
    expect(find.text('轻度线稿锐化 · 低负载'), findsOneWidget);
    expect(find.text('原画直出'), findsOneWidget);
    expect(find.text('强制超分'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));

    await tester.tap(find.text('FSR + CAS'));
    await tester.pump();
    expect(profile, UpscaleProfile.videoFsr);
    expect(closed, 1);

    await tester.tap(find.text('极致'));
    await tester.pump();
    expect(tier, ShaderTier.ultra);
    expect(closed, 2);

    await tester.tap(find.text('关闭'));
    await tester.pump();
    expect(off, isTrue);
    expect(closed, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'force upscale switch reports changes and explains the off state',
    (tester) async {
      bool? forced;
      await tester.pumpWidget(
        _app(
          AnimeShaderMenu(
            enabled: true,
            profile: UpscaleProfile.anime4k,
            tier: ShaderTier.balanced,
            accent: const Color(0xFF5BD6C4),
            onProfile: (_) {},
            onTier: (_) {},
            onOff: () {},
            onForce: (value) => forced = value,
            onClose: () {},
          ),
        ),
      );
      expect(find.text('强制超分'), findsOneWidget);
      expect(find.text('画质增强开启后生效'), findsNothing);
      await tester.tap(find.byKey(const Key('anime-force-upscale-switch')));
      await tester.pump();
      expect(forced, isTrue);

      await tester.pumpWidget(
        _app(
          AnimeShaderMenu(
            enabled: false,
            profile: UpscaleProfile.anime4k,
            tier: ShaderTier.balanced,
            forceUpscale: true,
            accent: const Color(0xFF5BD6C4),
            onProfile: (_) {},
            onTier: (_) {},
            onOff: () {},
            onForce: (_) {},
            onClose: () {},
          ),
        ),
      );
      expect(find.text('画质增强开启后生效'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('menu marks the off row when enhancement is disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        AnimeShaderMenu(
          enabled: false,
          profile: UpscaleProfile.anime4k,
          tier: ShaderTier.balanced,
          accent: const Color(0xFF5BD6C4),
          onProfile: (_) {},
          onTier: (_) {},
          onOff: () {},
          onClose: () {},
        ),
      ),
    );
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
