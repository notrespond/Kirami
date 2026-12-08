import 'dart:io';

import 'package:bilipure/core/comment/comment_cloud_link_parser.dart';
import 'package:bilipure/core/content/bili_emote_parser.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/pages/player/player_page.dart';
import 'package:bilipure/ui/pages/player/player_sidebar.dart';
import 'package:bilipure/ui/widgets/comment_cloud_link_cards.dart';
import 'package:bilipure/ui/widgets/comment_message.dart';
import 'package:bilipure/ui/widgets/comment_tile.dart';
import 'package:bilipure/ui/widgets/external_link_popconfirm.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

class _MemorySettingsStore extends SettingsStore {
  AppSettings _value = const AppSettings();

  @override
  Future<AppSettings> load() async => _value;

  @override
  Future<void> save(AppSettings settings) async {
    _value = settings;
  }
}

CommentItem _makeComment({
  required int rpid,
  required String message,
  List<CommentEmote> emotes = const [],
  List<String> jumpUrls = const [],
  List<CommentItem> previewReplies = const [],
  int replyCount = 0,
}) => CommentItem(
  rpid: rpid,
  root: rpid,
  parent: 0,
  mid: 1001,
  uname: '测试用户',
  avatarUrl: '',
  message: message,
  emotes: emotes,
  pictures: const [],
  likeCount: 12,
  replyCount: replyCount,
  createdAt: DateTime(2026, 12, 8, 10),
  previewReplies: previewReplies,
  jumpUrls: jumpUrls,
);

void main() {
  group('CommentCloudLinkParser', () {
    test('parses baidu ?pwd= and trailing extraction code formats', () {
      final fromPwd = CommentCloudLinkParser.parse(
        '链接：https://pan.baidu.com/s/1AbCdEfGh?pwd=wxyz 提取自取',
      );
      expect(fromPwd, hasLength(1));
      expect(fromPwd.first.provider, CommentCloudProvider.baidu);
      expect(
        fromPwd.first.uri.toString(),
        'https://pan.baidu.com/s/1AbCdEfGh?pwd=wxyz',
      );
      expect(fromPwd.first.code, 'wxyz');

      final trailing = CommentCloudLinkParser.parse(
        '自取 https://pan.baidu.com/s/1DemoPath 提取码: abcd，失效补档',
      );
      expect(trailing, hasLength(1));
      expect(trailing.first.provider, CommentCloudProvider.baidu);
      expect(trailing.first.code, 'abcd');
    });

    test('separates Chinese characters right after URL from link', () {
      final links = CommentCloudLinkParser.parse(
        '资源：https://pan.baidu.com/s/1abc提取码1234。',
      );
      expect(links, hasLength(1));
      expect(links.first.provider, CommentCloudProvider.baidu);
      expect(links.first.uri.toString(), 'https://pan.baidu.com/s/1abc');
      expect(links.first.code, '1234');
    });

    test('normalizes missing https scheme and handles inverted code order', () {
      final bareQuark = CommentCloudLinkParser.parse(
        'pan.quark.cn/s/xyz987654321 访问码：9Q8W',
      );
      expect(bareQuark, hasLength(1));
      expect(bareQuark.first.provider, CommentCloudProvider.quark);
      expect(
        bareQuark.first.uri.toString(),
        'https://pan.quark.cn/s/xyz987654321',
      );
      expect(bareQuark.first.code, '9Q8W');

      final inverted = CommentCloudLinkParser.parse(
        '提取码：8888 链接 https://alipan.com/s/demo12345',
      );
      expect(inverted, hasLength(1));
      expect(inverted.first.provider, CommentCloudProvider.aliyun);
      expect(inverted.first.code, '8888');
    });

    test('supports all configured cloud providers', () {
      final samples = <(String, CommentCloudProvider)>[
        ('https://pan.baidu.com/s/1baidu', CommentCloudProvider.baidu),
        ('https://pan.quark.cn/s/quark1', CommentCloudProvider.quark),
        ('https://alipan.com/s/ali1', CommentCloudProvider.aliyun),
        ('https://www.aliyundrive.com/s/ali2', CommentCloudProvider.aliyun),
        ('https://wwa.lanzoux.com/iLanzou1', CommentCloudProvider.lanzou),
        ('https://www.123pan.com/s/12345', CommentCloudProvider.pan123),
        ('https://123865.com/s/67890', CommentCloudProvider.pan123),
        ('https://drive.uc.cn/s/ucdemo', CommentCloudProvider.uc),
        ('https://cloud.189.cn/t/tianyidemo', CommentCloudProvider.tianyi),
        ('https://pan.xunlei.com/s/xunleidemo', CommentCloudProvider.xunlei),
        ('https://caiyun.139.com/m/i?demo', CommentCloudProvider.mobile),
        ('https://115.com/s/sw115demo', CommentCloudProvider.pan115),
        ('https://mypikpak.com/s/pikdemo', CommentCloudProvider.pikpak),
        ('https://share.weiyun.com/weidemo', CommentCloudProvider.weiyun),
        ('https://ctfile.com/f/ctdemo', CommentCloudProvider.ctfile),
      ];

      for (final (url, expectedProvider) in samples) {
        final parsed = CommentCloudLinkParser.parse(url);
        expect(parsed, hasLength(1), reason: 'Failed for $url');
        expect(parsed.first.provider, expectedProvider, reason: url);
      }
    });

    test('pairs multiple links in one comment with their own codes', () {
      final parsed = CommentCloudLinkParser.parse(
        '备用1：https://pan.baidu.com/s/1first 提取码: aa11\n'
        '备用2：https://pan.quark.cn/s/second 提取码: bb22',
      );
      expect(parsed, hasLength(2));
      expect(parsed[0].provider, CommentCloudProvider.baidu);
      expect(parsed[0].code, 'aa11');
      expect(parsed[1].provider, CommentCloudProvider.quark);
      expect(parsed[1].code, 'bb22');
    });

    test('merges structured jump_url entries from CommentItem.fromJson', () {
      final comment = CommentItem.fromJson({
        'rpid': 42,
        'root': 42,
        'parent': 0,
        'mid': 1001,
        'count': 0,
        'like': 5,
        'ctime': 1700000000,
        'member': {'mid': '1001', 'uname': '资源君'},
        'content': {
          'message': '查看这里 https://pan.baidu.com/s/1JumpMerge',
          'jump_url': {
            'https://pan.baidu.com/s/1JumpMerge?pwd=j9k2': {
              'title': '百度网盘',
              'pc_url': 'https://pan.baidu.com/s/1JumpMerge?pwd=j9k2',
            },
            'https://pan.quark.cn/s/JumpOnlyQuark': {
              'url': 'https://pan.quark.cn/s/JumpOnlyQuark',
            },
          },
        },
      });

      final parsed = CommentCloudLinkParser.parseComment(comment);
      expect(parsed, hasLength(2));
      expect(parsed[0].provider, CommentCloudProvider.baidu);
      expect(parsed[0].code, 'j9k2');
      expect(
        parsed[0].uri.toString(),
        'https://pan.baidu.com/s/1JumpMerge?pwd=j9k2',
      );
      expect(parsed[1].provider, CommentCloudProvider.quark);
    });

    test('ignores unrelated text, timecodes, BV IDs, and lookalike hosts', () {
      expect(
        CommentCloudLinkParser.parse(
          '01:23 这个镜头太强了，原视频 BV1xx411c7mD，提取码: 1234 也是随便写的',
        ),
        isEmpty,
      );
      expect(
        CommentCloudLinkParser.parse('https://notpan.baidu.com/s/1FakeHost'),
        isEmpty,
      );
      expect(CommentCloudLinkParser.parse('https://pan.baidu.com/'), isEmpty);
    });
  });

  group('AppSettings cloud link serialization', () {
    test('roundtrips commentCloudLinkEnabled and defaults legacy json true', () {
      const defaults = AppSettings();
      expect(defaults.commentCloudLinkEnabled, isTrue);

      final disabled = defaults.copyWith(commentCloudLinkEnabled: false);
      final encoded = disabled.toJson();
      expect(encoded['commentCloudLinkEnabled'], isFalse);

      final decoded = AppSettings.fromJson(encoded);
      expect(decoded.commentCloudLinkEnabled, isFalse);

      final legacy = AppSettings.fromJson(const {'version': 1});
      expect(legacy.commentCloudLinkEnabled, isTrue);
    });

    test('controller toggles and persists commentCloudLinkEnabled', () async {
      final dir = await Directory.systemTemp.createTemp('bilipure-cloud-cfg-');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final store = SettingsStore(directory: dir);
      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(store),
          initialSettingsProvider.overrideWithValue(const AppSettings()),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(appSettingsProvider.notifier)
          .setCommentCloudLinkEnabled(false);
      expect(container.read(appSettingsProvider).commentCloudLinkEnabled, isFalse);
      expect((await store.load()).commentCloudLinkEnabled, isFalse);

      await container
          .read(appSettingsProvider.notifier)
          .setCommentCloudLinkEnabled(true);
      expect((await store.load()).commentCloudLinkEnabled, isTrue);
    });
  });

  group('CommentCloudLinkCards widget', () {
    testWidgets(
      'renders badge/url/code, copies to clipboard, invokes open, respects M3E',
      (tester) async {
        final copiedCalls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<dynamic, dynamic>;
                copiedCalls.add(args['text']?.toString() ?? '');
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final openedUris = <Uri>[];
        final link = CommentCloudLinkParser.parse(
          'https://pan.baidu.com/s/1DemoLink?pwd=abcd',
        ).first;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 800,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: CommentCloudLinkCards(
                    links: [link],
                    onOpen: (uri) async => openedUris.add(uri),
                  ),
                ),
              ),
            ),
          ),
        );

        final listFinder = find.byKey(const Key('comment-cloud-link-list'));
        expect(listFinder, findsOneWidget);
        expect(find.text('百度网盘'), findsOneWidget);
        // Redundant URL wall is tucked into Tooltip rather than printed inline.
        expect(find.text('pan.baidu.com/s/1DemoLink?pwd=abcd'), findsNothing);
        expect(
          find.byTooltip('https://pan.baidu.com/s/1DemoLink?pwd=abcd'),
          findsOneWidget,
        );
        expect(find.text('abcd'), findsOneWidget);
        expect(find.text('打开'), findsOneWidget);

        final pillSize = tester.getSize(listFinder);
        expect(pillSize.height, lessThanOrEqualTo(32));
        expect(pillSize.width, lessThan(360));

        // M3E visual checks scoped to CommentCloudLinkCards
        final cardsFinder = find.byType(CommentCloudLinkCards);
        expect(
          find.descendant(
            of: cardsFinder,
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: cardsFinder,
            matching: find.byType(ScaleTransition),
          ),
          findsNothing,
        );
        final codeText = tester.widget<Text>(find.text('abcd'));
        expect(
          codeText.style?.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
        for (final text in tester.widgetList<Text>(find.byType(Text))) {
          final weight = text.style?.fontWeight;
          if (weight != null) {
            expect(weight.value, lessThanOrEqualTo(FontWeight.w600.value));
          }
        }

        // Copy extraction code directly to clipboard mock
        await tester.tap(find.text('abcd'));
        await tester.pump();
        expect(copiedCalls, ['abcd']);
        expect(find.text('已复制提取码 abcd'), findsOneWidget);

        // Wait for toast timer or dismiss before next tap
        await tester.pump(const Duration(seconds: 3));

        // Copy full URL
        await tester.tap(find.byTooltip('复制链接'));
        await tester.pump();
        expect(copiedCalls, ['abcd', 'https://pan.baidu.com/s/1DemoLink?pwd=abcd']);
        expect(find.text('已复制网盘链接'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));

        // Tap open: auto-copies extraction code and triggers onOpen
        await tester.tap(find.text('打开'));
        await tester.pump();
        expect(copiedCalls.last, 'abcd');
        expect(openedUris, [
          Uri.parse('https://pan.baidu.com/s/1DemoLink?pwd=abcd'),
        ]);
      },
    );
  });

  group('CommentTile integration', () {
    testWidgets(
      'shows cloud cards on root & sub-replies and reacts to settings toggle',
      (tester) async {
        final store = _MemorySettingsStore();
        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialSettingsProvider.overrideWithValue(const AppSettings()),
          ],
        );
        addTearDown(container.dispose);

        final comment = _makeComment(
          rpid: 100,
          message: '整理合集 [doge] https://pan.baidu.com/s/1RootFile 提取码: root',
          emotes: const [
            CommentEmote(key: '[doge]', url: '', width: 24, height: 24),
          ],
          replyCount: 1,
          previewReplies: [
            _makeComment(
              rpid: 101,
              message: '楼中楼补档 https://pan.quark.cn/s/SubFile 访问码: qk99',
            ),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: CommentTile(aid: 0, comment: comment),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('comment-cloud-link-list')), findsOneWidget);
        expect(find.text('百度网盘'), findsOneWidget);
        expect(find.text('root'), findsOneWidget);
        expect(find.text('1 条回复'), findsOneWidget);

        await tester.tap(find.text('1 条回复'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('comment-cloud-link-list')), findsNWidgets(2));
        expect(find.text('百度网盘'), findsOneWidget);
        expect(find.text('root'), findsOneWidget);
        expect(find.text('夸克网盘'), findsOneWidget);
        expect(find.text('qk99'), findsOneWidget);

        await container
            .read(appSettingsProvider.notifier)
            .setCommentCloudLinkEnabled(false);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('comment-cloud-link-list')), findsNothing);
        expect(find.text('百度网盘'), findsNothing);
        expect(find.text('夸克网盘'), findsNothing);

        await container
            .read(appSettingsProvider.notifier)
            .setCommentCloudLinkEnabled(true);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('comment-cloud-link-list')), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Video description cloud link recognition', () {
    test('parses Xunlei description link and VideoDetail.fromJson desc_v2', () {
      final parsed = CommentCloudLinkParser.parse(
        '钢铁雄心4最新门前惊雷安装教程\n'
        '传送们: pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
      );
      expect(parsed, hasLength(1));
      expect(parsed.first.provider, CommentCloudProvider.xunlei);
      expect(
        parsed.first.uri.toString(),
        'https://pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
      );
      expect(parsed.first.code, 'jc4q');

      final detail = VideoDetail.fromJson({
        'aid': 10,
        'bvid': 'BV1xx411c7mD',
        'title': '合集教程',
        'tid': 17,
        'cid': 100,
        'desc': '-',
        'desc_v2': [
          {'raw_text': '工具包：', 'type': 1},
          {
            'raw_text': 'pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
            'type': 1,
          },
        ],
        'pages': [
          {'cid': 100, 'page': 1, 'part': 'P1', 'duration': 60},
        ],
      });
      final fromDescV2 = CommentCloudLinkParser.parse(detail.description);
      expect(fromDescV2, hasLength(1));
      expect(fromDescV2.first.provider, CommentCloudProvider.xunlei);
      expect(fromDescV2.first.code, 'jc4q');
    });

    testWidgets(
      'PlayerVideoInfoCard renders description cloud cards even while collapsed and reacts to toggle',
      (tester) async {
        final store = _MemorySettingsStore();
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final session = PlayerSession(service: BiliPlaybackService(client));
        final content = FakeContentService(
          commentItems: const [],
          replyItems: const [],
          relatedItems: const [],
        );
        addTearDown(() {
          session.dispose();
          client.close();
        });

        session.video = VideoDetail(
          aid: 10,
          bvid: 'BV1xx411c7mD',
          title: '安装教程测试',
          tid: 17,
          cid: 100,
          duration: const Duration(minutes: 3),
          pic: '',
          ownerName: 'UP主',
          ownerFace: '',
          description:
              '第一行前置说明\n'
              '第二行注意事项\n'
              '第三行更新说明\n'
              '传送门: pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
          viewCount: 1000,
          danmakuCount: 10,
          pages: const [
            VideoPageEntry(
              cid: 100,
              page: 1,
              part: '正片',
              duration: Duration(minutes: 3),
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            contentServiceProvider.overrideWith((ref) async => content),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 680,
                    child: PlayerVideoInfoCard(session: session),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('展开'), findsOneWidget);
        expect(find.byKey(const Key('video-detail-cloud-links')), findsOneWidget);
        expect(find.text('迅雷云盘'), findsOneWidget);
        expect(find.text('jc4q'), findsOneWidget);

        await tester.tap(find.byKey(const Key('video-detail-description-toggle')));
        await tester.pumpAndSettle();
        expect(find.text('收起'), findsOneWidget);
        expect(find.text('迅雷云盘'), findsOneWidget);

        await container
            .read(appSettingsProvider.notifier)
            .setCommentCloudLinkEnabled(false);
        await tester.pumpAndSettle();
        expect(find.text('迅雷云盘'), findsNothing);
        expect(find.text('jc4q'), findsNothing);

        await container
            .read(appSettingsProvider.notifier)
            .setCommentCloudLinkEnabled(true);
        await tester.pumpAndSettle();
        expect(find.text('迅雷云盘'), findsOneWidget);
        expect(find.text('jc4q'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PlayerVideoInfoCard hides expand toggle when short description fits within 2 lines',
      (tester) async {
        final store = _MemorySettingsStore();
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final session = PlayerSession(service: BiliPlaybackService(client));
        final content = FakeContentService(
          commentItems: const [],
          replyItems: const [],
          relatedItems: const [],
        );
        addTearDown(() {
          session.dispose();
          client.close();
        });

        session.video = VideoDetail(
          aid: 12,
          bvid: 'BV1zz411c7mF',
          title: '短简介测试',
          tid: 17,
          cid: 102,
          duration: const Duration(minutes: 2),
          pic: '',
          ownerName: 'UP主',
          ownerFace: '',
          description:
              '钢铁雄心4最新门前惊雷安装教程\n'
              '传送们: pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q\n',
          viewCount: 100,
          danmakuCount: 1,
          pages: const [
            VideoPageEntry(
              cid: 102,
              page: 1,
              part: 'P1',
              duration: Duration(minutes: 2),
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            contentServiceProvider.overrideWith((ref) async => content),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 900,
                    child: PlayerVideoInfoCard(session: session),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('video-detail-description-toggle')),
          findsNothing,
        );
        expect(find.text('展开'), findsNothing);
        expect(find.byKey(const Key('video-detail-cloud-links')), findsOneWidget);
        expect(find.text('迅雷云盘'), findsOneWidget);
        expect(find.text('jc4q'), findsOneWidget);

        // When narrowed so the 2nd line wraps onto a 3rd line, expand toggle appears.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 400,
                    child: PlayerVideoInfoCard(session: session),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('video-detail-description-toggle')),
          findsOneWidget,
        );
        expect(find.text('展开'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PlayerSidebar info tab omits duplicated description and cloud cards',
      (tester) async {
        final store = _MemorySettingsStore();
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final session = PlayerSession(service: BiliPlaybackService(client));
        final detail = VideoDetail(
          aid: 11,
          bvid: 'BV1yy411c7mE',
          title: '侧栏简介网盘测试',
          tid: 17,
          cid: 101,
          duration: const Duration(minutes: 2),
          pic: '',
          ownerName: '资源UP',
          ownerFace: '',
          description:
              '钢铁雄心4最新门前惊雷安装教程\n'
              '传送们: pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
          viewCount: 500,
          danmakuCount: 5,
          pages: const [
            VideoPageEntry(
              cid: 101,
              page: 1,
              part: 'P1',
              duration: Duration(minutes: 2),
            ),
          ],
        );
        session.video = detail;
        session.currentCid = 101;
        session.currentPage = detail.pages.first;

        final content = FakeContentService(
          commentItems: const [],
          replyItems: const [],
          relatedItems: const [],
        );
        addTearDown(() {
          session.dispose();
          client.close();
        });

        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            contentServiceProvider.overrideWith((ref) async => content),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SizedBox(
                  width: 380,
                  height: 720,
                  child: PlayerSidebar(session: session),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('player-tab-info')));
        await tester.pumpAndSettle();

        expect(find.text('资源UP'), findsOneWidget);
        expect(find.textContaining('钢铁雄心4最新门前惊雷安装教程'), findsNothing);
        expect(
          find.byKey(const Key('player-sidebar-cloud-links')),
          findsNothing,
        );
        expect(find.text('迅雷云盘'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'BiliEmoteParser, CommentMessage, and PlayerVideoInfoCard highlight and open HTTP and bare links',
      (tester) async {
        final recognizers = <TapGestureRecognizer>[];
        final opened = <String>[];
        const primary = Color(0xFF4CAF50);
        final span = BiliEmoteParser.buildRichSpan(
          message:
              '传送门 pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q 与 '
              'https://www.biligame.com/detail/?id=110895，以及 01:23',
          emotes: const [],
          primaryColor: primary,
          onSeek: (_) {},
          onOpenLink: opened.add,
          recognizers: recognizers,
        );
        expect(recognizers, hasLength(2));
        final linkSpans = span.children!
            .whereType<TextSpan>()
            .where((child) => child.recognizer != null)
            .toList();
        expect(linkSpans, hasLength(2));
        expect(linkSpans[0].style?.color, primary);
        expect(linkSpans[0].style?.decoration, TextDecoration.underline);
        expect(
          linkSpans[0].text,
          'pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
        );
        expect(linkSpans[1].text, 'https://www.biligame.com/detail/?id=110895');
        for (final recognizer in recognizers) {
          recognizer.onTap?.call();
        }
        expect(opened, [
          'https://pan.xunlei.com/s/VOuuOSR4KTmLa0DLJPsoNs7lA1?pwd=jc4q',
          'https://www.biligame.com/detail/?id=110895',
        ]);
        for (final recognizer in recognizers) {
          recognizer.dispose();
        }

        final commentOpened = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: CommentMessage(
                message: '详情见 https://www.bilibili.com/video/BV1GJ411x7h7',
                emotes: const [],
                onOpenLink: commentOpened.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final commentRich = tester.widget<RichText>(
          find.descendant(
            of: find.byType(CommentMessage),
            matching: find.byType(RichText),
          ),
        );
        TapGestureRecognizer? commentRecognizer;
        commentRich.text.visitChildren((inlineSpan) {
          if (inlineSpan is TextSpan && inlineSpan.recognizer != null) {
            commentRecognizer = inlineSpan.recognizer as TapGestureRecognizer?;
          }
          return true;
        });
        expect(commentRecognizer, isNotNull);
        commentRecognizer!.onTap?.call();
        expect(commentOpened, ['https://www.bilibili.com/video/BV1GJ411x7h7']);

        final store = _MemorySettingsStore();
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final session = PlayerSession(service: BiliPlaybackService(client));
        final content = FakeContentService(
          commentItems: const [],
          replyItems: const [],
          relatedItems: const [],
        );
        addTearDown(() {
          session.dispose();
          client.close();
        });
        session.video = const VideoDetail(
          aid: 12,
          bvid: 'BV1yy411c7mF',
          title: '简介链接高亮测试',
          tid: 17,
          cid: 102,
          duration: Duration(minutes: 2),
          pic: '',
          ownerName: '作者',
          ownerFace: '',
          description: '官网：https://www.biligame.com/detail/?id=110895',
          viewCount: 10,
          danmakuCount: 1,
          pages: [
            VideoPageEntry(
              cid: 102,
              page: 1,
              part: 'P1',
              duration: Duration(minutes: 2),
            ),
          ],
        );
        final container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            contentServiceProvider.overrideWith((ref) async => content),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SizedBox(
                  width: 680,
                  child: PlayerVideoInfoCard(session: session),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final richTexts = tester.widgetList<RichText>(
          find.descendant(
            of: find.byKey(const Key('video-detail')),
            matching: find.byType(RichText),
          ),
        );
        final hasHighlightedDescLink = richTexts.any((rich) {
          var found = false;
          rich.text.visitChildren((child) {
            if (child is TextSpan &&
                child.text == 'https://www.biligame.com/detail/?id=110895' &&
                child.recognizer != null &&
                child.style?.decoration == TextDecoration.underline) {
              found = true;
            }
            return true;
          });
          return found;
        });
        expect(hasHighlightedDescLink, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'clicking comment link opens external browser Popconfirm and dismisses cleanly on comment list scroll',
      (tester) async {
        final openedUris = <Uri>[];
        debugExternalLinkOpenerOverride = (uri) async => openedUris.add(uri);
        addTearDown(() {
          debugExternalLinkOpenerOverride = null;
          dismissExternalLinkPopconfirm();
        });

        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 520,
                height: 360,
                child: ListView.builder(
                  controller: scrollController,
                  itemCount: 30,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: CommentMessage(
                      message: index == 0
                          ? '请看 https://www.bilibili.com/video/BV1GJ411x7h7'
                          : '普通占位评论 #$index',
                      emotes: const [],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger the link inside SelectionArea without overriding onOpenLink.
        final firstCommentRich = tester.widget<RichText>(
          find
              .descendant(
                of: find.byType(CommentMessage).first,
                matching: find.byType(RichText),
              )
              .first,
        );
        TapGestureRecognizer? linkRecognizer;
        firstCommentRich.text.visitChildren((inlineSpan) {
          if (inlineSpan is TextSpan && inlineSpan.recognizer != null) {
            linkRecognizer = inlineSpan.recognizer as TapGestureRecognizer?;
          }
          return true;
        });
        expect(linkRecognizer, isNotNull);
        linkRecognizer!.onTapUp?.call(
          TapUpDetails(
            kind: PointerDeviceKind.mouse,
            globalPosition: const Offset(160, 42),
          ),
        );
        linkRecognizer!.onTap?.call();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('external-link-popconfirm')),
          findsOneWidget,
        );
        expect(find.text('外部打开？'), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const Key('external-link-popconfirm'))).height,
          lessThanOrEqualTo(48),
        );
        expect(openedUris, isEmpty);

        // Scrolling the comment list must engage immediately and dismiss the
        // Popconfirm cleanly without leaving an orphaned popup or throwing when
        // the origin CommentMessage item scrolls out of view.
        final listCenter = tester.getCenter(find.byType(ListView));
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: listCenter,
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pump();
        expect(scrollController.offset, greaterThan(0));
        expect(
          find.byKey(const Key('external-link-popconfirm')),
          findsNothing,
        );

        scrollController.jumpTo(800);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Scroll back to top, re-open Popconfirm, and confirm opening externally.
        scrollController.jumpTo(0);
        await tester.pumpAndSettle();
        final topRich = tester.widget<RichText>(
          find
              .descendant(
                of: find.byType(CommentMessage).first,
                matching: find.byType(RichText),
              )
              .first,
        );
        TapGestureRecognizer? topRecognizer;
        topRich.text.visitChildren((inlineSpan) {
          if (inlineSpan is TextSpan && inlineSpan.recognizer != null) {
            topRecognizer = inlineSpan.recognizer as TapGestureRecognizer?;
          }
          return true;
        });
        topRecognizer!.onTapUp?.call(
          TapUpDetails(
            kind: PointerDeviceKind.mouse,
            globalPosition: const Offset(160, 42),
          ),
        );
        topRecognizer!.onTap?.call();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('external-link-popconfirm')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('external-link-popconfirm-confirm')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('external-link-popconfirm')),
          findsNothing,
        );
        expect(openedUris, [
          Uri.parse('https://www.bilibili.com/video/BV1GJ411x7h7'),
        ]);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
