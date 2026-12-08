import 'package:bilipure/core/router/app_router.dart';
import 'package:bilipure/core/router/kirami_page_transitions.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import 'package:bilipure/ui/widgets/command_palette_modal.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets(
    'desktop MaterialPageRoute fades out cleanly without vertical displacement or scale',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark).copyWith(
            platform: TargetPlatform.windows,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(
                      body: Center(child: Text('Detail Page')),
                    ),
                  ),
                ),
                child: const Text('Push'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Push'));
      await tester.pumpAndSettle();
      expect(find.text('Detail Page'), findsOneWidget);

      final beforePop = tester.getTopLeft(find.text('Detail Page'));
      Navigator.of(tester.element(find.text('Detail Page'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 55));

      expect(tester.getTopLeft(find.text('Detail Page')), beforePop);
      expect(
        find.ancestor(
          of: find.text('Detail Page'),
          matching: find.byType(SlideTransition),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.text('Detail Page'),
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(find.text('Detail Page'), findsNothing);
    },
  );

  testWidgets(
    'mobile MaterialPageRoute preserves horizontal Cupertino parallax transition',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark).copyWith(
            platform: TargetPlatform.android,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(
                      body: Center(child: Text('Mobile Detail')),
                    ),
                  ),
                ),
                child: const Text('Push'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Push'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(
        find.ancestor(
          of: find.text('Mobile Detail'),
          matching: find.byType(CupertinoPageTransition),
        ),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets('CommandPaletteModal uses pure fade with no BackdropFilter or ScaleTransition', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.build(Brightness.dark).copyWith(
            platform: TargetPlatform.windows,
          ),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showCommandPalette(context, ref),
                child: const Text('Open Palette'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Palette'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));

    expect(find.byType(CommandPaletteModal), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(
      find.ancestor(
        of: find.byType(CommandPaletteModal),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.byType(CommandPaletteModal),
        matching: find.byType(SlideTransition),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.byType(CommandPaletteModal),
        matching: find.byType(FadeTransition),
      ),
      findsWidgets,
    );
  });

  testWidgets('PiliToast locks Y translation to zero during close reverse fade', (
    tester,
  ) async {
    late BuildContext source;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              source = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    PiliToast.show(
      source,
      '关闭不掉头',
      duration: const Duration(milliseconds: 400),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final settledCenter = tester.getCenter(find.text('关闭不掉头'));

    // Wait past duration so toast starts reverse dismissal.
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getCenter(find.text('关闭不掉头')), settledCenter);

    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('关闭不掉头'), findsNothing);
  });

  testWidgets('GoRouter secondary page pops on desktop with zero SlideTransition', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => buildAppRoutePage(
            context,
            state,
            const Scaffold(body: Center(child: Text('Home Root'))),
          ),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => buildAppRoutePage(
            context,
            state,
            const Scaffold(body: Center(child: Text('Detail Route'))),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.build(Brightness.dark).copyWith(
          platform: TargetPlatform.windows,
        ),
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();

    router.push('/detail');
    await tester.pumpAndSettle();
    final settledPos = tester.getTopLeft(find.text('Detail Route'));

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.getTopLeft(find.text('Detail Route')), settledPos);
    expect(
      find.ancestor(
        of: find.text('Detail Route'),
        matching: find.byType(SlideTransition),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(find.text('Detail Route'), findsNothing);
  });

  testWidgets('GoRouter secondary page keeps mobile Cupertino parallax route', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => buildAppRoutePage(
            context,
            state,
            const Scaffold(body: Center(child: Text('Mobile Root'))),
          ),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => buildAppRoutePage(
            context,
            state,
            const Scaffold(body: Center(child: Text('Mobile Route'))),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.build(Brightness.dark).copyWith(
          platform: TargetPlatform.android,
        ),
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();

    router.push('/detail');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(
      find.ancestor(
        of: find.text('Mobile Route'),
        matching: find.byType(CupertinoPageTransition),
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
  });

  test('KiramiDesktopFadeTransitionBuilder documents exact enter/exit durations', () {
    const builder = KiramiDesktopFadeTransitionBuilder();
    expect(builder.transitionDuration, const Duration(milliseconds: 150));
    expect(
      builder.reverseTransitionDuration,
      const Duration(milliseconds: 110),
    );
    expect(
      KiramiDesktopFadeTransitionBuilder.isDesktopPlatform(TargetPlatform.windows),
      isTrue,
    );
    expect(
      KiramiDesktopFadeTransitionBuilder.isDesktopPlatform(TargetPlatform.android),
      isFalse,
    );
  });
}
