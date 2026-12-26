import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'providers/app_settings_provider.dart';
import 'providers/cover_theme_provider.dart';
import 'providers/local_asr_provider.dart';
import 'providers/player_providers.dart';
import 'services/window_resize_controller.dart';
import 'ui/widgets/player_stage_overlays.dart';
import 'utils/first_frame_probe_driver.dart';
import 'utils/memory_probe_driver.dart';

class BiliPureApp extends ConsumerWidget {
  const BiliPureApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.read(localAsrBootstrapProvider);
    final settings = ref.watch(appSettingsProvider);
    final coverTint = settings.followCoverColor
        ? ref.watch(coverThemeProvider).tint
        : null;
    final immersive = ref.watch(immersivePlayerProvider);
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Kirami',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.build(
        Brightness.light,
        palette: settings.palette,
        accent: coverTint,
      ),
      darkTheme: AppTheme.build(
        Brightness.dark,
        palette: settings.palette,
        accent: coverTint,
      ),
      themeMode: settings.themeMode,
      themeAnimationDuration: const Duration(milliseconds: 240),
      builder: (context, child) {
        final background = immersive
            ? kBiliPlayerCanvasColor
            : Theme.of(context).scaffoldBackgroundColor;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          WindowResizeController.instance.setBackgroundColor(background);
        });
        final appContent = MemoryProbeDriver(
          router: router,
          child: FirstFrameProbeDriver(
            router: router,
            child: child ?? const SizedBox.shrink(),
          ),
        );
        // Work around Flutter 3.47.9 (engine 89c39edfdf) Windows crash in
        // AccessibilityBridge::CreateRemoveReparentedNodesUpdate
        // (accessibility_bridge.cc:249): when ui::AXTree drops a node during
        // fullscreen/GlobalKey reparenting, std::find returns end() and passes
        // (size_t)-4 to memmove, corrupting the heap (0xC0000005).
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
          return ExcludeSemantics(child: appContent);
        }
        return appContent;
      },
      routerConfig: router,
    );
  }
}
