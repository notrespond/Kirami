import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/bangumi_channel.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_preferences_provider.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/ui/pages/profile/profile_page.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('profile uses the centered desktop card and dense actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? clipboardText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>;
        clipboardText = args['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final info = ProfileInfo(
      mid: 2,
      name: '测试 UP',
      face: 'https://i0.hdslb.com/face.jpg',
      sign: '签名',
      level: 6,
      isVip: true,
      vipLabel: '年度大会员',
      following: false,
      followingCount: 12,
      follower: 3456,
      likeCount: 78900,
      archiveCount: 1,
      ipLocation: '上海',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_SignedInAccount.new),
          profileInfoProvider(2).overrideWith((ref) async => info),
          profileVideosProvider.overrideWith(
            (ref, key) async => ProfileVideoPage(
              items: [
                VideoSummary(
                  bvid: 'BV1xx411c7mD',
                  title: '投稿视频',
                  coverUrl: '//i0.hdslb.com/cover.jpg',
                  ownerName: '测试 UP',
                  durationText: '01:00',
                  viewCount: 1,
                  danmakuCount: 2,
                  ownerMid: 2,
                ),
              ],
              hasMore: false,
              fallback: false,
            ),
          ),
          profileDynamicsProvider.overrideWith(
            (ref, mid) async =>
                const ProfileDynamicPage(items: [], hasMore: false),
          ),
          profileFavoritesProvider(2).overrideWith(
            () => _FakeFavoritesController(2, const [
              ProfileFavoriteFolder(
                id: 11,
                title: '测试收藏',
                count: 0,
                coverUrl: '',
                isPrivate: false,
              ),
            ]),
          ),
          profileBangumiCountProvider(2).overrideWith((ref) async => 1),
          profileBangumiProvider((mid: 2, type: 1, status: 0)).overrideWith(
            () => _FakeBangumiController(
              (mid: 2, type: 1, status: 0),
              const ProfileBangumiState(
                items: [
                  FollowedBangumi(
                    seasonId: 112827,
                    seasonType: 1,
                    title: '测试番剧',
                    subtitle: '测试别名',
                    coverUrl: '',
                    url: 'https://www.bilibili.com/bangumi/play/ss112827',
                    progressText: '看到第5话 0:11',
                    totalEpisodes: 13,
                    rawProgress: '看到第5话 0:11',
                    updateText: '更新至第5话',
                    followStatus: 2,
                    latestEpId: 9001,
                  ),
                ],
                page: 1,
                hasMore: false,
                total: 1,
              ),
            ),
          ),
          historyShadowProvider.overrideWith((ref) async => false),
        ],
        child: const MaterialApp(home: Scaffold(body: ProfilePage(mid: 2))),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('profile-card')), findsOneWidget);
    final cardSurface = tester.widget<Container>(
      find.byKey(const Key('profile-card')),
    );
    expect(cardSurface.clipBehavior, Clip.antiAlias);
    expect((cardSurface.decoration! as BoxDecoration).border, isNull);
    final foreground = cardSurface.foregroundDecoration! as BoxDecoration;
    final border = foreground.border! as Border;
    expect(border.top.width, 1.5);
    expect(border.top.strokeAlign, BorderSide.strokeAlignInside);
    expect(
      tester.getSize(find.byKey(const Key('profile-page'))).width,
      lessThanOrEqualTo(1120),
    );
    expect(find.byType(OutlinedButton), findsNothing);

    final signature = tester.widget<Text>(find.text('签名'));
    expect(signature.style?.fontSize, 13);
    expect(signature.style?.fontWeight, FontWeight.w400);
    final signatureContext = tester.element(find.text('签名'));
    expect(
      signature.style?.color,
      Theme.of(signatureContext).colorScheme.onSurface.withValues(alpha: 0.86),
    );

    expect(find.byKey(const Key('profile-uid-capsule')), findsOneWidget);
    expect(find.byKey(const Key('profile-ip-capsule')), findsOneWidget);
    expect(find.text('UID'), findsOneWidget);
    expect(find.text('IP 属地：上海'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('profile-uid-capsule'))).height,
      21,
    );
    expect(
      tester.getSize(find.byKey(const Key('profile-ip-capsule'))).height,
      21,
    );

    final stats = tester.widget<Container>(
      find.byKey(const Key('profile-stats')),
    );
    final statsContext = tester.element(find.byKey(const Key('profile-stats')));
    final statsDecoration = stats.decoration! as BoxDecoration;
    expect(statsDecoration.borderRadius, BorderRadius.circular(14));
    expect(statsDecoration.border, isNull);
    expect(
      statsDecoration.color,
      Theme.of(statsContext).colorScheme.surfaceContainerLow,
    );
    expect(find.byKey(const Key('profile-stat-coins')), findsOneWidget);
    expect(find.byKey(const Key('profile-stat-bcoin')), findsOneWidget);
    expect(find.byKey(const Key('profile-stat-following')), findsOneWidget);
    expect(find.byKey(const Key('profile-stat-followers')), findsOneWidget);
    expect(find.byKey(const Key('profile-stat-likes')), findsNothing);
    expect(find.text('硬币'), findsOneWidget);
    expect(find.text('B币'), findsOneWidget);
    final followingValue = tester.widget<Text>(find.text('12'));
    expect(followingValue.style?.fontSize, 15.5);
    expect(followingValue.style?.fontWeight, FontWeight.w500);
    expect(followingValue.style?.fontFamily, isNull);
    final followingLabel = tester.widget<Text>(find.text('关注'));
    expect(followingLabel.style?.fontSize, 10.5);
    expect(followingLabel.style?.fontWeight, FontWeight.w500);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const Key('profile-uid-capsule'))),
    );
    await tester.pump(const Duration(milliseconds: 200));
    final copyOpacity = tester.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byKey(const Key('profile-uid-capsule')),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(copyOpacity.opacity, 1);

    await tester.tap(find.byKey(const Key('profile-uid-capsule')));
    await tester.pump();
    expect(clipboardText, '2');
    expect(find.text('已复制 UID: 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));

    Color? statColor(String key) {
      final container = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(AnimatedContainer),
        ),
      );
      return (container.decoration! as BoxDecoration).color;
    }

    await mouse.moveTo(
      tester.getCenter(find.byKey(const Key('profile-stat-following'))),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      statColor('profile-stat-following'),
      Colors.black.withValues(alpha: 0.05),
    );
    await mouse.moveTo(
      tester.getCenter(find.byKey(const Key('profile-stat-coins'))),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(statColor('profile-stat-following'), Colors.transparent);
    expect(statColor('profile-stat-coins'), Colors.transparent);

    expect(tester.getSize(find.byKey(const Key('profile-history'))).height, 32);
    expect(
      tester.getSize(find.byKey(const Key('profile-settings'))).height,
      32,
    );
    expect(find.byKey(const Key('profile-tab-0')), findsOneWidget);
    final tabRect = tester.getRect(find.byKey(const Key('profile-tab-0')));
    expect(tabRect.height, 42);
    final indicatorRect = tester.getRect(
      find.byKey(const Key('profile-tab-indicator-投稿视频')),
    );
    expect(indicatorRect.width, 24);
    expect(indicatorRect.height, 2);
    expect(indicatorRect.bottom, closeTo(tabRect.bottom, 0.5));
    expect(find.byKey(const Key('profile-tab-3')), findsOneWidget);

    final card = tester.widget<BiliVideoCard>(find.byType(BiliVideoCard));
    expect(card.video.avatarUrl, 'https://i0.hdslb.com/face.jpg');
    expect(card.showAuthor, isFalse);
    expect(
      find.descendant(
        of: find.byType(BiliVideoCard),
        matching: find.text('UP'),
      ),
      findsNothing,
    );
    expect(find.byIcon(Icons.article_outlined), findsOneWidget);

    await tester.tap(find.byKey(const Key('profile-tab-2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('测试收藏'), findsOneWidget);
    expect(find.text('空收藏夹'), findsOneWidget);
    expect(find.byIcon(Icons.folder_open_rounded), findsOneWidget);
    final folderSurface = find.byKey(const Key('favorite-folder-hover-frame-11'));
    expect(folderSurface, findsOneWidget);
    final folderBox = tester.widget<AnimatedContainer>(folderSurface);
    expect(folderBox.foregroundDecoration, isNull);
    expect((folderBox.decoration! as BoxDecoration).border, isNotNull);
    await mouse.moveTo(tester.getCenter(folderSurface));
    await tester.pumpAndSettle();
    final hoveredFolderBox = tester.widget<AnimatedContainer>(folderSurface);
    expect(hoveredFolderBox.transform!.entry(1, 3), -2);
    expect(hoveredFolderBox.decoration, isNotNull);

    await tester.tap(find.byKey(const Key('favorite-folder-menu-11')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-folder-edit-11')), findsOneWidget);
    expect(find.byKey(const Key('favorite-folder-delete-11')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-folder-edit-11')), findsNothing);

    await tester.tap(find.byKey(const Key('profile-new-favorite-folder')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-folder-editor')), findsOneWidget);
    await tester.tap(find.byKey(const Key('favorite-folder-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-folder-editor')), findsNothing);

    await tester.tap(find.byKey(const Key('profile-tab-3')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('测试番剧'), findsOneWidget);
    expect(find.text('更新至第5话'), findsOneWidget);
    expect(find.text('看到第5话 0:11'), findsOneWidget);
    expect(
      find.byKey(const Key('profile-bangumi-menu-112827')),
      findsOneWidget,
    );
    final bangumiSurface = find.byKey(
      const Key('profile-bangumi-hover-frame-112827'),
    );
    expect(bangumiSurface, findsOneWidget);
    final bangumiBox = tester.widget<AnimatedContainer>(bangumiSurface);
    expect(bangumiBox.foregroundDecoration, isNull);
    expect((bangumiBox.decoration! as BoxDecoration).border, isNotNull);
    await mouse.moveTo(tester.getCenter(bangumiSurface));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedContainer>(bangumiSurface).transform!.entry(1, 3),
      -2,
    );

    await tester.enterText(
      find.byKey(const Key('profile-bangumi-search')),
      '别名',
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();
    expect(find.text('测试番剧'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('profile-bangumi-search')),
      '不存在',
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();
    expect(find.text('测试番剧'), findsNothing);
    expect(find.textContaining('没有匹配'), findsOneWidget);
    expect(
      find.byKey(const Key('profile-bangumi-search-empty-clear')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('profile-bangumi-search-empty-clear')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.text('测试番剧'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile hides the IP capsule when no location is available', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final info = ProfileInfo(
      mid: 3,
      name: '测试 UP',
      face: '',
      sign: '',
      level: 0,
      isVip: false,
      vipLabel: '',
      following: true,
      followingCount: 261,
      follower: 5916000,
      likeCount: 0,
      archiveCount: 0,
      ipLocation: null,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_SignedInAccount.new),
          profileInfoProvider(3).overrideWith((ref) async => info),
          profileVideosProvider.overrideWith(
            (ref, key) async => const ProfileVideoPage(
              items: [],
              hasMore: false,
              fallback: false,
            ),
          ),
          profileDynamicsProvider.overrideWith(
            (ref, mid) async =>
                const ProfileDynamicPage(items: [], hasMore: false),
          ),
          profileFavoritesProvider(3)
              .overrideWith(() => _FakeFavoritesController(3, const [])),
          profileBangumiCountProvider(3).overrideWith((ref) async => 0),
          historyShadowProvider.overrideWith((ref) async => false),
        ],
        child: const MaterialApp(home: ProfilePage(mid: 3)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('profile-ip-capsule')), findsNothing);
    expect(find.text('IP 属地未公开'), findsNothing);
    expect(find.textContaining('IP 属地：'), findsNothing);
    expect(find.byKey(const Key('profile-stat-coins')), findsNothing);
    expect(find.byKey(const Key('profile-stat-bcoin')), findsNothing);
    expect(find.byKey(const Key('profile-stat-following')), findsOneWidget);
    expect(find.byKey(const Key('profile-stat-followers')), findsOneWidget);
    expect(find.text('591.6万'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _FakeFavoritesController extends ProfileFavoritesController {
  _FakeFavoritesController(super.mid, this.folders);

  final List<ProfileFavoriteFolder> folders;

  @override
  Future<List<ProfileFavoriteFolder>> build() async => folders;
}

class _FakeBangumiController extends ProfileBangumiController {
  _FakeBangumiController(super.query, this.value);

  final ProfileBangumiState value;

  @override
  Future<ProfileBangumiState> build() async => value;
}

class _SignedInAccount extends AccountController {
  @override
  Future<Account> build() async => const Account(
    mid: 2,
    name: '测试 UP',
    avatarUrl: '',
    vip: VipInfo(type: 2, status: 1),
  );
}
