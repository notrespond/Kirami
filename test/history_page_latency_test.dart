import 'package:bilipure/models/history_entry.dart';
import 'package:bilipure/providers/history_provider.dart';
import 'package:bilipure/ui/pages/history/history_page.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyHistory extends HistoryController {
  @override
  Future<List<HistoryEntry>> build() async => const [];
}

void main() {
  testWidgets('history defers its local read until after the nav frame', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [historyProvider.overrideWith(_EmptyHistory.new)],
        child: const MaterialApp(home: Scaffold(body: HistoryPage())),
      ),
    );
    expect(find.byType(PiliLoader), findsOneWidget);
    expect(find.text('暂无观看历史'), findsNothing);

    await tester.pump(const Duration(milliseconds: 119));
    expect(find.byType(PiliLoader), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2));
    await tester.pump();
    await tester.pump();
    expect(find.text('暂无观看历史'), findsOneWidget);
  });
}
