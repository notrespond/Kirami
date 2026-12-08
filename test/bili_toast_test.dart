import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _message = '已复制链接';

Finder _fadeFor(String message) => find.ancestor(
  of: find.text(message),
  matching: find.byType(FadeTransition),
);

double _opacity(WidgetTester tester, String message) =>
    tester.widget<FadeTransition>(_fadeFor(message).first).opacity.value;

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('toast placement, matte surface and action ($brightness)', (
      tester,
    ) async {
      var actions = 0;
      var underlying = 0;
      late BuildContext source;
      final theme = AppTheme.build(brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                source = context;
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: TextButton(
                    onPressed: () => underlying++,
                    child: const Text('底层按钮'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      PiliToast.show(
        source,
        _message,
        kind: PiliToastKind.success,
        icon: Icons.check_rounded,
        action: PiliToastAction(label: '撤销', onPressed: () => actions++),
      );
      await tester.pump();
      final text = find.text(_message);
      final start = tester.getCenter(text);
      expect(_opacity(tester, _message), 0);
      await tester.pump(const Duration(milliseconds: 160));
      expect(_opacity(tester, _message), 1);
      expect(start.dy - tester.getCenter(text).dy, closeTo(10, 0.01));

      final pill = find
          .ancestor(of: text, matching: find.byType(DecoratedBox))
          .first;
      final rect = tester.getRect(pill);
      final screen = tester.getRect(find.byType(Scaffold));
      expect(rect.center.dx, screen.center.dx);
      expect(screen.bottom - rect.bottom, 28);
      expect(rect.width, greaterThanOrEqualTo(220));
      expect(rect.width, lessThanOrEqualTo(460));
      expect(rect.width, lessThan(screen.width));
      final decoration =
          tester.widget<DecoratedBox>(pill).decoration as BoxDecoration;
      expect(
        decoration.color,
        brightness == Brightness.dark ? const Color(0xFF23232B) : Colors.white,
      );
      expect(decoration.borderRadius, BorderRadius.circular(10));
      expect((decoration.border! as Border).top.width, 1);
      final style = tester.widget<Text>(text).style!;
      expect(style.fontSize, 13);
      expect(style.fontWeight, FontWeight.w400);
      expect(
        style.color,
        brightness == Brightness.dark
            ? const Color(0xFFE4E4E7)
            : const Color(0xFF27272A),
      );
      final icon = tester.widget<Icon>(find.byIcon(Icons.check_rounded));
      expect(icon.size, 15);
      expect(icon.color, const Color(0xFF4ADE80));

      await tester.tap(find.text('撤销'));
      await tester.pump();
      expect(actions, 1);
      expect(underlying, 0);
      await tester.pump(const Duration(milliseconds: 140));
      expect(find.text(_message), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('hover pauses the action toast countdown', (tester) async {
    late BuildContext source;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            source = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    PiliToast.show(
      source,
      _message,
      duration: const Duration(milliseconds: 500),
      action: PiliToastAction(label: '撤销', onPressed: () {}),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text(_message)));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text(_message), findsOneWidget);
    await gesture.moveTo(const Offset(0, 0));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 140));
    expect(find.text(_message), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('latest toast replaces the old one and fades out on its own', (
    tester,
  ) async {
    late BuildContext source;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            source = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    PiliToast.show(source, '旧提示');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    PiliToast.show(source, '最新提示');
    await tester.pump();
    expect(find.text('旧提示'), findsNothing);
    expect(find.text('最新提示'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 2401));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    expect(find.text('最新提示'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog toast uses the root overlay', (tester) async {
    late BuildContext source;
    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) {
              source = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    showDialog<void>(
      context: source,
      builder: (context) => Dialog(
        child: TextButton(
          onPressed: () => PiliToast.show(context, _message),
          child: const Text('弹窗内触发'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('弹窗内触发'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final toast = find.text(_message);
    expect(toast, findsOneWidget);
    final context = tester.element(toast);
    expect(Overlay.of(context), Overlay.of(source, rootOverlay: true));
    expect(
      find.ancestor(of: toast, matching: find.byType(Dialog)),
      findsNothing,
    );
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
