import 'package:bilipure/ui/widgets/skeleton/bili_loading_transition.dart';
import 'package:bilipure/ui/widgets/skeleton/bili_shimmer_skeleton.dart';
import 'package:bilipure/ui/widgets/skeleton/bili_skeleton_templates.dart';
import 'package:bilipure/ui/widgets/skeleton/staggered_reveal_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('home video skeleton renders uniform card bones', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: HomeVideoSkeletonGrid())),
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('home-video-skeleton')), findsOneWidget);
    expect(find.byType(BiliSkeletonBone), findsWidgets);
    expect(find.byType(ShaderMask), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bangumi skeleton renders a responsive grid', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: BangumiSkeletonGrid()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('bangumi-skeleton')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search skeleton renders the video grid', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SearchSkeletonView())),
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('search-skeleton')), findsOneWidget);
    expect(find.byType(BiliSkeletonBone), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('comment and danmaku skeletons render fixed rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(child: CommentSkeletonList()),
              Expanded(child: DanmakuPoolSkeleton()),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('comment-list-skeleton')), findsOneWidget);
    expect(find.byKey(const Key('danmaku-pool-skeleton')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all skeleton templates fit a narrow window', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final child in const [
      HomeVideoSkeletonGrid(),
      SingleChildScrollView(child: BangumiSkeletonGrid()),
      SearchSkeletonView(),
      CommentSkeletonList(),
      DanmakuPoolSkeleton(),
    ]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('loading transition keeps the skeleton for 150ms', (
    tester,
  ) async {
    var loading = true;
    late StateSetter setState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setter) {
              setState = setter;
              return BiliLoadingTransition(
                loading: loading,
                skeleton: const Text('skeleton'),
                child: const Text('content'),
              );
            },
          ),
        ),
      ),
    );
    expect(find.text('skeleton'), findsOneWidget);
    expect(find.text('content'), findsNothing);

    await tester.pump(const Duration(milliseconds: 50));
    setState(() => loading = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('skeleton'), findsOneWidget);
    expect(find.text('content'), findsNothing);

    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('content'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('skeleton'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('staggered reveal completes after its index delay', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StaggeredRevealItem(index: 2, child: Text('item')),
        ),
      ),
    );
    expect(find.text('item'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.pump(const Duration(milliseconds: 360));
    final opacity = tester.widget<Opacity>(
      find.descendant(
        of: find.byType(StaggeredRevealItem),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacity.opacity, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion shows static bones and content', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(child: CommentSkeletonList()),
                Expanded(
                  child: StaggeredRevealItem(index: 2, child: Text('item')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final opacity = tester.widget<Opacity>(
      find.descendant(
        of: find.byType(StaggeredRevealItem),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacity.opacity, 1);
    expect(tester.takeException(), isNull);
  });
}
