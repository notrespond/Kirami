import 'dart:async';

import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/models/bangumi_character_detail.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_detail_page.dart';
import 'package:bilipure/features/anime/ui/character_detail_page.dart';
import 'package:bilipure/ui/widgets/bili_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _FakeDetailCatalog
    implements AnimeMetadataProvider, BangumiCharacterProvider {
  _FakeDetailCatalog(this.detail, {this.characterCompleter});

  final AnimeSubjectDetail detail;
  final Completer<BangumiCharacterDetail>? characterCompleter;

  @override
  Future<BangumiCharacterDetail> fetchCharacterDetail({
    int? characterId,
    AnimeCharacter? fallback,
    CancelToken? cancelToken,
  }) async {
    if (characterCompleter != null) return characterCompleter!.future;
    return BangumiCharacterDetail(
      id: characterId ?? 1,
      name: fallback?.name ?? '角色',
      localizedName: '芙莉莲',
      role: fallback?.role,
      summary: '精灵魔法使简介',
      attributes: const [
        BangumiCharacterAttribute(label: '性别', value: '女'),
        BangumiCharacterAttribute(label: '身高', value: '160cm'),
      ],
      actors: const [BangumiCharacterPerson(id: 7575, name: '种崎敦美')],
      appearances: const [
        BangumiCharacterSubject(
          staffRole: '主角',
          playable: true,
          item: AnimeItem(
            key: 'bangumi:400602',
            title: '葬送的芙莉莲',
            coverUrl: '',
            source: AnimeCatalogSource.bangumi,
          ),
        ),
      ],
      enriched: true,
    );
  }

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => const [];

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async =>
      const AnimeIndexPage(items: [], page: 1, hasMore: false);

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) async =>
      const [];

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) async => const [];

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async => detail;
}

class _EmptyProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

AnimeSubjectDetail _detail({bool full = true}) => AnimeSubjectDetail(
  id: 'pgc:1',
  title: '测试番',
  originalTitle: 'テスト',
  coverUrl: '',
  summary: full ? '这是一段测试简介，用来验证简介区的渲染。' : '',
  airDate: '2026-01-01',
  statusText: '全12话',
  area: '日本 / TV',
  score: full ? 8.6 : null,
  ratingCount: full ? 1200 : null,
  rank: full ? 42 : null,
  scoreBuckets: full ? {1: 1, 8: 20, 9: 30, 10: 10} : const {},
  tags: full ? const ['奇幻', '冒险'] : const [],
  characters: full
      ? const [
          AnimeCharacter(name: '角色A', role: '主角', cvName: '声优A'),
          AnimeCharacter(name: '角色B', role: '配角', cvName: '声优B'),
        ]
      : const [],
  staffGroups: full
      ? const [
          AnimeStaffGroup(role: '导演', names: ['导演A']),
          AnimeStaffGroup(role: '音乐', names: ['音乐A']),
        ]
      : const [],
  relations: full
      ? const [
          AnimeRelation(
            relationType: '续集',
            playable: true,
            item: AnimeItem(
              key: 'pgc:2',
              title: '续作',
              coverUrl: '',
              seasonId: 2,
              source: AnimeCatalogSource.pgc,
            ),
          ),
        ]
      : const [],
  metadataSource: 'bili_pgc',
);

const _staffPreview = '导演A / 导演B / 导演C / 导演D 等 5 人';

AnimeSubjectDetail _staffDetail() => const AnimeSubjectDetail(
  id: 'pgc:1',
  title: '测试番',
  coverUrl: '',
  summary: '',
  staffGroups: [
    AnimeStaffGroup(role: '原作', names: ['原作A']),
    AnimeStaffGroup(role: '导演', names: ['导演A', '导演B', '导演C', '导演D', '导演E']),
    AnimeStaffGroup(role: '总作画监督', names: ['总作监A']),
    AnimeStaffGroup(role: '作画监督', names: ['作监A']),
    AnimeStaffGroup(role: '原画', names: ['原画A', '原画B']),
    AnimeStaffGroup(role: '摄影', names: ['摄影A']),
  ],
  metadataSource: 'bili_pgc',
);

Future<void> _pump(
  WidgetTester tester,
  AnimeSubjectDetail detail, {
  Brightness brightness = Brightness.dark,
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final container = ProviderContainer(
    overrides: [
      biliAnimeCatalogProvider.overrideWith(
        (ref) async => _FakeDetailCatalog(detail),
      ),
      animeProgressProvider.overrideWith(_EmptyProgress.new),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.build(brightness),
        home: const Scaffold(
          body: AnimeDetailPage(
            request: AnimeDetailRequest(
              item: AnimeItem(
                key: 'pgc:1',
                title: '测试番',
                coverUrl: '',
                seasonId: 1,
                source: AnimeCatalogSource.pgc,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders the six detail sections', (tester) async {
    await _pump(tester, _detail());
    expect(find.text('测试番'), findsWidgets);
    expect(find.text('简介'), findsOneWidget);
    expect(find.text('角色与声优'), findsOneWidget);
    expect(find.text('制作信息'), findsOneWidget);
    expect(find.text('关联作品'), findsOneWidget);
    expect(find.text('8.6'), findsOneWidget);
    expect(find.text('Rank #42'), findsOneWidget);
    expect(find.text('立即播放'), findsOneWidget);
    expect(find.text('追番'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders in light theme', (tester) async {
    await _pump(tester, _detail(), brightness: Brightness.light);
    expect(find.text('测试番'), findsWidgets);
    expect(find.text('简介'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders at narrow width without overflow', (tester) async {
    await _pump(tester, _detail(), size: const Size(480, 900));
    expect(find.text('简介'), findsOneWidget);
    expect(find.text('角色与声优'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'staff section only shows whitelisted roles with a four-name cap',
    (tester) async {
      await _pump(tester, _staffDetail());

      expect(find.text('原作'), findsOneWidget);
      expect(find.text('总作画监督'), findsOneWidget);
      expect(find.text(_staffPreview), findsOneWidget);
      expect(find.text('导演E'), findsNothing);

      // 「作画监督」「原画」「摄影」等生产职位默认折叠。
      expect(find.text('作画监督'), findsNothing);
      expect(find.text('原画'), findsNothing);
      expect(find.text('摄影'), findsNothing);
      expect(find.text('作监A'), findsNothing);

      final preview = tester.widget<Text>(find.text(_staffPreview));
      expect(preview.maxLines, 2);
      expect(preview.overflow, TextOverflow.ellipsis);

      // 6 个职位共 11 人次。
      expect(find.text('完整名单 (11)'), findsOneWidget);
    },
  );

  testWidgets('staff full list button opens a scrollable complete dialog', (
    tester,
  ) async {
    await _pump(tester, _staffDetail());

    final button = find.text('完整名单 (11)');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('完整名单'), findsOneWidget);
    expect(find.text('共 11 人'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );

    // 完整名单保留全部原始职位与所有人名。
    expect(find.text('作画监督'), findsOneWidget);
    expect(find.text('原画'), findsOneWidget);
    expect(find.text('摄影'), findsOneWidget);
    expect(find.text('作监A'), findsOneWidget);
    expect(find.textContaining('原画A / 原画B'), findsOneWidget);
    expect(find.textContaining('导演A / 导演B / 导演C / 导演D / 导演E'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('staff section hides full list button when nothing collapsed', (
    tester,
  ) async {
    await _pump(tester, _detail());
    expect(find.text('制作信息'), findsOneWidget);
    expect(find.textContaining('完整名单'), findsNothing);
  });

  testWidgets('hides empty sections', (tester) async {
    await _pump(tester, _detail(full: false));
    expect(find.text('简介'), findsNothing);
    expect(find.text('角色与声优'), findsNothing);
    expect(find.text('制作信息'), findsNothing);
    expect(find.text('关联作品'), findsNothing);
    expect(find.text('8.6'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tapping character card navigates to CharacterDetailPage with instant placeholder and Bangumi hydration',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final completer = Completer<BangumiCharacterDetail>();
      final detail = AnimeSubjectDetail(
        id: 'bangumi:400602',
        title: '葬送的芙莉莲',
        coverUrl: '',
        summary: '后日谈奇幻动画',
        characters: const [
          AnimeCharacter(
            id: 86246,
            name: 'フリーレン',
            role: '主角',
            cvName: '种崎敦美',
          ),
        ],
        metadataSource: 'bangumi',
      );
      final fake = _FakeDetailCatalog(detail, characterCompleter: completer);

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const AnimeDetailPage(
              request: AnimeDetailRequest(
                item: AnimeItem(
                  key: 'bangumi:400602',
                  title: '葬送的芙莉莲',
                  coverUrl: '',
                  source: AnimeCatalogSource.bangumi,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/anime/character',
            builder: (context, state) => CharacterDetailPage(
              request: state.extra! as CharacterDetailRequest,
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bangumiAnimeCatalogProvider.overrideWith((ref) async => fake),
            biliAnimeCatalogProvider.overrideWith((ref) async => fake),
            animeProgressProvider.overrideWith(_EmptyProgress.new),
          ],
          child: MaterialApp.router(
            theme: AppTheme.build(Brightness.dark),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      final card = find.text('フリーレン');
      expect(card, findsOneWidget);
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));

      // First-frame placeholder renders name & CV immediately before API returns.
      expect(find.text('フリーレン'), findsNWidgets(2));
      expect(find.text('种崎敦美'), findsOneWidget);
      expect(find.text('未知'), findsNothing);

      completer.complete(
        const BangumiCharacterDetail(
          id: 86246,
          name: 'フリーレン',
          localizedName: '芙莉莲',
          role: '主角',
          summary: '活了千年的精灵魔法使',
          attributes: [
            BangumiCharacterAttribute(label: '性别', value: '女'),
            BangumiCharacterAttribute(label: '身高', value: '160cm'),
          ],
          actors: [BangumiCharacterPerson(id: 7575, name: '种崎敦美')],
          appearances: [
            BangumiCharacterSubject(
              staffRole: '主角',
              playable: true,
              item: AnimeItem(
                key: 'bangumi:400602',
                title: '葬送的芙莉莲',
                coverUrl: '',
                source: AnimeCatalogSource.bangumi,
              ),
            ),
          ],
          enriched: true,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('芙莉莲'), findsWidgets);
      expect(find.text('活了千年的精灵魔法使'), findsOneWidget);
      expect(find.text('关联出演作品'), findsOneWidget);
      expect(find.textContaining('160cm', findRichText: true), findsOneWidget);
      expect(find.text('未知'), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('character avatars align to topCenter to keep heads visible', (
    tester,
  ) async {
    await _pump(
      tester,
      const AnimeSubjectDetail(
        id: 'bangumi:1',
        title: '测试番',
        coverUrl: '',
        summary: '',
        characters: [
          AnimeCharacter(
            id: 1,
            name: '佐藤こはる',
            role: '主角',
            avatarUrl: 'https://lain.bgm.tv/pic/crt/m/12/34/1.jpg',
            cvName: '伊藤美来',
          ),
        ],
        metadataSource: 'bangumi',
      ),
    );
    final avatarFinder = find.byWidgetPredicate(
      (widget) =>
          widget is BiliNetworkImage &&
          widget.url == 'https://lain.bgm.tv/pic/crt/m/12/34/1.jpg',
    );
    final avatarImage = tester.widget<BiliNetworkImage>(avatarFinder);
    expect(avatarImage.alignment, Alignment.topCenter);
    final renderedImage = tester.widget<Image>(
      find.descendant(of: avatarFinder, matching: find.byType(Image)),
    );
    expect(renderedImage.alignment, Alignment.topCenter);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tags are static display chips while +N expands and collapses', (
    tester,
  ) async {
    final manyTags = [for (var i = 1; i <= 12; i++) '标签$i'];
    await _pump(
      tester,
      AnimeSubjectDetail(
        id: 'bangumi:2',
        title: '测试番',
        coverUrl: '',
        summary: '',
        tags: manyTags,
        metadataSource: 'bangumi',
      ),
    );

    expect(find.text('标签1'), findsOneWidget);
    expect(find.text('标签11'), findsNothing);
    expect(find.text('+2'), findsOneWidget);
    expect(
      find.ancestor(of: find.text('标签1'), matching: find.byType(InkWell)),
      findsNothing,
    );

    // Tapping a tag does not open any source picker / dialog.
    await tester.tap(find.text('标签1'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    // Expanding/collapsing hidden tags still works.
    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();
    expect(find.text('标签11'), findsOneWidget);
    expect(find.text('标签12'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('标签11'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'full staff dialog separates core and production sections and filters cleanly',
    (tester) async {
      await _pump(tester, _staffDetail(), size: const Size(1100, 820));

      final button = find.text('完整名单 (11)');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.text('核心主创'), findsOneWidget);
      expect(find.text('制作阵容'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      final search = find.byKey(const Key('staff-dialog-search'));
      expect(search, findsOneWidget);

      await tester.enterText(search, '原画B');
      await tester.pumpAndSettle();
      final listScope = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(SingleChildScrollView),
      );
      expect(find.text('核心主创'), findsNothing);
      expect(find.text('制作阵容'), findsOneWidget);
      expect(
        find.descendant(of: listScope, matching: find.text('原画')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: listScope, matching: find.text('原画B')),
        findsOneWidget,
      );
      expect(find.text('摄影'), findsNothing);

      await tester.enterText(search, '不存在的人名');
      await tester.pumpAndSettle();
      expect(find.text('未找到匹配的职位或人名'), findsOneWidget);

      await tester.tap(find.byTooltip('清空'));
      await tester.pumpAndSettle();
      expect(find.text('核心主创'), findsOneWidget);
      expect(find.text('摄影'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
