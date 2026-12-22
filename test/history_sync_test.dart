import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/profile_settings_service.dart';
import 'package:bilipure/core/history/bili_history_service.dart';
import 'package:bilipure/core/history/history_store.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/features/anime/metadata/pili_bili_pgc_adapter.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/history_entry.dart';
import 'package:bilipure/models/profile_privacy.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/history_provider.dart';
import 'package:bilipure/providers/profile_preferences_provider.dart';
import 'package:bilipure/ui/pages/history/history_page.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryHistoryStore extends HistoryStore {
  HistoryLocalState _state = const HistoryLocalState();

  @override
  Future<List<HistoryEntry>> load() async => _state.items;

  @override
  Future<void> save(List<HistoryEntry> entries) async {
    _state = HistoryLocalState(items: List.unmodifiable(entries));
  }

  @override
  Future<HistoryLocalState> loadState() async => _state;

  @override
  Future<void> saveState(HistoryLocalState state) async {
    _state = state;
  }
}

class _SignedInAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 888,
    name: '测试账号',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _FakeProfileSettingsService implements ProfileSettingsService {
  _FakeProfileSettingsService({this.shadow = false});

  bool shadow;

  @override
  Future<bool> historyShadow({CancelToken? cancelToken}) async => shadow;

  @override
  Future<ProfilePrivacySettings> privacy({CancelToken? cancelToken}) async =>
      const ProfilePrivacySettings({});

  @override
  Future<void> setHistoryShadow(bool value, {CancelToken? cancelToken}) async {
    shadow = value;
  }

  @override
  Future<void> updatePrivacy({
    required ProfilePrivacyField field,
    required bool value,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> updateSignature(String sign, {CancelToken? cancelToken}) async {}
}

class _FakeHistorySyncService implements HistorySyncService {
  List<CloudHistoryPage> pages = const [];
  final List<Map<String, Object?>> cursorCalls = [];
  final List<Map<String, Object?>> heartbeats = [];
  CloudVideoProgress? videoProgress;
  Completer<void>? fetchGate;

  @override
  Future<CloudHistoryPage> fetchCursor({
    int max = 0,
    int viewAt = 0,
    String business = '',
    int ps = 30,
    CancelToken? cancelToken,
  }) async {
    final gate = fetchGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    cursorCalls.add({
      'max': max,
      'viewAt': viewAt,
      'business': business,
      'ps': ps,
    });
    if (viewAt == 0 && pages.isNotEmpty) return pages.first;
    if (pages.length > 1) return pages[1];
    return const CloudHistoryPage(
      items: [],
      cursor: CloudHistoryCursor(max: 0, viewAt: 0, business: '', ps: 0),
      hasMore: false,
    );
  }

  @override
  Future<CloudVideoProgress?> fetchVideoProgress(
    String bvid, {
    required int cid,
    int aid = 0,
    CancelToken? cancelToken,
  }) async => videoProgress;

  @override
  Future<void> reportHeartbeat({
    required int aid,
    required int cid,
    String bvid = '',
    required int playedSeconds,
    bool completed = false,
    bool isPgc = false,
    int seasonId = 0,
    int epId = 0,
    int subType = 0,
    CancelToken? cancelToken,
  }) async {
    heartbeats.add({
      'aid': aid,
      'cid': cid,
      'bvid': bvid,
      'playedSeconds': playedSeconds,
      'completed': completed,
      'isPgc': isPgc,
      'seasonId': seasonId,
      'epId': epId,
      'subType': subType,
    });
  }
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Map<String, dynamic> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final payload = handler(options);
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

void main() {
  group('HistoryEntry.fromCloudJson', () {
    test('parses archive & pgc entries and filters live/article', () {
      final archive = HistoryEntry.fromCloudJson({
        'title': '手机端看的视频',
        'cover': 'http://i0.hdslb.com/a.jpg',
        'author_name': 'UP主',
        'author_mid': 42,
        'view_at': 1700001000,
        'duration': 600,
        'progress': 125,
        'tag_name': '科技',
        'history': {
          'oid': 101,
          'bvid': 'BV1cloud001',
          'cid': 202,
          'part': 'P1',
          'business': 'archive',
        },
      });
      expect(archive, isNotNull);
      expect(archive!.kind, 'video');
      expect(archive.bvid, 'BV1cloud001');
      expect(archive.cid, 202);
      expect(archive.position, const Duration(seconds: 125));
      expect(archive.completed, isFalse);
      expect(archive.coverUrl, 'https://i0.hdslb.com/a.jpg');

      final pgcFinished = HistoryEntry.fromCloudJson({
        'title': '跨设备看的番剧',
        'covers': ['//i0.hdslb.com/b.jpg'],
        'badge': '番剧',
        'show_title': '第 5 话',
        'view_at': 1700002000,
        'duration': 1440,
        'progress': -1,
        'uri': 'https://www.bilibili.com/bangumi/play/ep9005',
        'history': {
          'oid': 3001,
          'epid': 9005,
          'cid': 777,
          'business': 'pgc',
        },
      });
      expect(pgcFinished, isNotNull);
      expect(pgcFinished!.kind, 'pgc');
      expect(pgcFinished.seasonId, 3001);
      expect(pgcFinished.epId, 9005);
      expect(pgcFinished.completed, isTrue);
      expect(pgcFinished.position, const Duration(seconds: 1440));
      expect(pgcFinished.historyKey, 'pgc:3001');

      final live = HistoryEntry.fromCloudJson({
        'title': '直播间',
        'view_at': 1700003000,
        'history': {'oid': 999, 'business': 'live'},
      });
      expect(live, isNull);
    });
  });

  group('BiliHistoryService', () {
    test('requests cursor, video progress, and sends heartbeat with csrf', () async {
      final jar = CookieJar();
      await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
        Cookie('bili_jct', 'csrf_token_123'),
        Cookie('buvid3', 'buvid3_test'),
        Cookie('buvid4', 'buvid4_test'),
      ]);
      final requests = <RequestOptions>[];
      final client = BiliDioClient(
        cookies: CookieService(jar),
        adapter: _MockAdapter((options) {
          requests.add(options);
          if (options.path == ApiConstants.navigation) {
            return {
              'code': 0,
              'data': {
                'wbi_img': {
                  'img_url': 'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
                  'sub_url': 'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
                },
              },
            };
          }
          if (options.path == ApiConstants.historyCursor) {
            return {
              'code': 0,
              'data': {
                'cursor': {
                  'max': 10,
                  'view_at': 1700000000,
                  'business': 'archive',
                  'ps': 30,
                },
                'list': [
                  {
                    'title': '云端条目',
                    'view_at': 1700000500,
                    'duration': 300,
                    'progress': 80,
                    'history': {
                      'oid': 55,
                      'bvid': 'BV1abc',
                      'cid': 66,
                      'business': 'archive',
                    },
                  },
                ],
              },
            };
          }
          if (options.path.startsWith(ApiConstants.playerV2)) {
            return {
              'code': 0,
              'data': {'last_play_time': 45000, 'last_play_cid': 66},
            };
          }
          return {'code': 0, 'data': {}};
        }),
      );
      final service = BiliHistoryService(client);
      final page = await service.fetchCursor();
      expect(page.items, hasLength(1));
      expect(page.hasMore, isTrue);

      final progress = await service.fetchVideoProgress('BV1abc', cid: 66);
      expect(progress?.lastPlayTimeMs, 45000);
      expect(progress?.lastPlayCid, 66);

      await service.reportHeartbeat(
        aid: 55,
        cid: 66,
        bvid: 'BV1abc',
        playedSeconds: 300,
        completed: true,
        isPgc: true,
        seasonId: 8,
        epId: 9,
        subType: 1,
      );
      final hb = requests.last;
      expect(hb.path, ApiConstants.historyHeartbeat);
      final form = hb.data as Map<String, Object?>;
      expect(form['played_time'], -1);
      expect(form['play_type'], 4);
      expect(form['type'], 4);
      expect(form['sid'], 8);
      expect(form['epid'], 9);
      expect(form['csrf'], 'csrf_token_123');
    });
  });

  group('HistoryController sync & local-only delete', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('bilipure-hsync-');
    });

    tearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    test('merges cloud history, keeps local-only tombstones, and respects historyShadow', () async {
      final store = HistoryStore(directory: directory);
      final syncService = _FakeHistorySyncService()
        ..pages = [
          CloudHistoryPage(
            items: [
              HistoryEntry(
                bvid: 'BVother',
                aid: 11,
                title: '其他设备看过',
                coverUrl: '',
                ownerName: 'UP',
                cid: 22,
                duration: const Duration(minutes: 5),
                position: const Duration(minutes: 2),
                qualityLabel: '动画',
                updatedAt: DateTime.fromMillisecondsSinceEpoch(1700002000000),
                completed: false,
              ),
              HistoryEntry(
                bvid: 'BVlocal',
                aid: 12,
                title: '两端都有',
                coverUrl: '',
                ownerName: 'UP',
                cid: 33,
                duration: const Duration(minutes: 10),
                position: const Duration(minutes: 4),
                qualityLabel: '',
                updatedAt: DateTime.fromMillisecondsSinceEpoch(1700001000000),
                completed: false,
              ),
            ],
            cursor: const CloudHistoryCursor(
              max: 11,
              viewAt: 1700000900,
              business: 'archive',
              ps: 30,
            ),
            hasMore: true,
          ),
          CloudHistoryPage(
            items: [
              HistoryEntry(
                bvid: 'BVolder',
                aid: 13,
                title: '第二页历史',
                coverUrl: '',
                ownerName: 'UP',
                cid: 44,
                duration: const Duration(minutes: 4),
                position: const Duration(minutes: 1),
                qualityLabel: '',
                updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000500000),
                completed: false,
              ),
            ],
            cursor: const CloudHistoryCursor(
              max: 0,
              viewAt: 0,
              business: '',
              ps: 0,
            ),
            hasMore: false,
          ),
        ];
      final settingsService = _FakeProfileSettingsService(shadow: false);

      final container = ProviderContainer(
        overrides: [
          historyStoreProvider.overrideWithValue(store),
          accountProvider.overrideWith(_SignedInAccount.new),
          historySyncServiceProvider.overrideWith((_) async => syncService),
          profileSettingsServiceProvider.overrideWith((_) async => settingsService),
        ],
      );
      addTearDown(container.dispose);

      await container.read(accountProvider.future);
      container.read(historyCloudSyncProvider);
      await container.read(historyProvider.future);
      final notifier = container.read(historyProvider.notifier);
      await notifier.refresh();

      final items = container.read(historyProvider).asData?.value ?? [];
      expect(items.map((e) => e.bvid), ['BVother', 'BVlocal']);

      await notifier.loadMore();
      final afterLoadMore = container.read(historyProvider).asData?.value ?? [];
      expect(afterLoadMore.map((e) => e.bvid), ['BVother', 'BVlocal', 'BVolder']);

      // Delete BVother locally: cloud refresh must not resurrect the old timestamp.
      await notifier.remove('BVother');
      await notifier.refresh();
      expect(
        (container.read(historyProvider).asData?.value ?? []).map((e) => e.bvid),
        ['BVlocal'],
      );

      // Clear locally: old cloud entries stay hidden on refresh.
      await notifier.clear();
      await notifier.refresh();
      expect(container.read(historyProvider).asData?.value, isEmpty);

      // Recording sends heartbeat when shadow is off, and skips when shadow is on.
      await notifier.record(
        bvid: 'BVplay',
        aid: 99,
        cid: 88,
        title: '正在观看',
        coverUrl: '',
        ownerName: 'UP',
        duration: const Duration(minutes: 8),
        position: const Duration(seconds: 40),
        qualityLabel: '1080P',
      );
      await Future<void>.delayed(Duration.zero);
      expect(syncService.heartbeats, hasLength(1));
      expect(syncService.heartbeats.first['cid'], 88);

      settingsService.shadow = true;
      notifier.invalidateHistoryShadowCache();
      await notifier.record(
        bvid: 'BVplay2',
        aid: 100,
        cid: 89,
        title: '无痕观看',
        coverUrl: '',
        ownerName: 'UP',
        duration: const Duration(minutes: 8),
        position: const Duration(seconds: 45),
        qualityLabel: '1080P',
      );
      await Future<void>.delayed(Duration.zero);
      expect(syncService.heartbeats, hasLength(1));
    });
  });

  group('PGC progress parsing & HistoryPage', () {
    test('parsePgcSeason extracts user_status.progress', () {
      final season = parsePgcSeason(555, {
        'title': '测试番剧',
        'type': 1,
        'episodes': [
          {
            'id': 701,
            'aid': 10,
            'cid': 20,
            'bvid': 'BVep1',
            'title': '1',
            'long_title': '第一话',
            'duration': 1440000,
          },
        ],
        'user_status': {
          'progress': {
            'last_ep_id': 701,
            'last_ep_index': '1',
            'last_time': 320,
          },
        },
      });
      expect(season.progress?.lastEpId, 701);
      expect(season.progress?.lastTimeSeconds, 320);
    });

    testWidgets('HistoryPage renders sync action and local-only clear prompt', (
      tester,
    ) async {
      final syncService = _FakeHistorySyncService()
        ..pages = [
          CloudHistoryPage(
            items: [
              HistoryEntry(
                bvid: 'BVmobile',
                aid: 1,
                title: '手机刚看过的视频',
                coverUrl: '',
                ownerName: '测试UP',
                duration: const Duration(minutes: 10),
                position: const Duration(minutes: 3),
                qualityLabel: '科普',
                updatedAt: DateTime(2026, 12, 7, 17, 40),
                completed: false,
              ),
            ],
            cursor: const CloudHistoryCursor(
              max: 0,
              viewAt: 0,
              business: '',
              ps: 0,
            ),
            hasMore: false,
          ),
        ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            historyStoreProvider.overrideWithValue(_InMemoryHistoryStore()),
            accountProvider.overrideWith(_SignedInAccount.new),
            historySyncServiceProvider.overrideWith((_) async => syncService),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: const Scaffold(body: HistoryPage()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('history-sync')), findsOneWidget);
      expect(find.text('手机刚看过的视频'), findsOneWidget);

      await tester.tap(find.byKey(const Key('history-clear')));
      await tester.pumpAndSettle();
      expect(find.textContaining('不会删除 B 站账号云端记录'), findsOneWidget);
    });

    testWidgets('HistoryPage sync button rotates Icons.sync_rounded counter-clockwise while syncing', (
      tester,
    ) async {
      final gate = Completer<void>();
      final syncService = _FakeHistorySyncService()
        ..fetchGate = gate
        ..pages = [
          const CloudHistoryPage(
            items: [],
            cursor: CloudHistoryCursor(max: 0, viewAt: 0, business: '', ps: 0),
            hasMore: false,
          ),
        ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            historyStoreProvider.overrideWithValue(_InMemoryHistoryStore()),
            accountProvider.overrideWith(_SignedInAccount.new),
            historySyncServiceProvider.overrideWith((_) async => syncService),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: const Scaffold(body: HistoryPage()),
          ),
        ),
      );

      // Wait for HistoryPage's 120ms ready delay, cloud sync start, then advance ticker.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 225));

      final syncButton = find.byKey(const Key('history-sync'));
      expect(syncButton, findsOneWidget);
      final buttonWidget = tester.widget<IconButton>(syncButton);
      expect(buttonWidget.onPressed, isNull);
      expect(buttonWidget.tooltip, '正在同步云端历史');
      expect(
        find.descendant(
          of: syncButton,
          matching: find.byIcon(Icons.refresh_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: syncButton,
          matching: find.byIcon(Icons.sync_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: syncButton, matching: find.byType(PiliLoader)),
        findsNothing,
      );

      final rotation = tester.widget<RotationTransition>(
        find.descendant(
          of: syncButton,
          matching: find.byType(RotationTransition),
        ),
      );
      expect(rotation.turns.value, lessThan(0));

      gate.complete();
      await tester.pumpAndSettle();

      final finishedWidget = tester.widget<IconButton>(syncButton);
      expect(finishedWidget.onPressed, isNotNull);
      expect(finishedWidget.tooltip, '同步云端历史');
      final settledRotation = tester.widget<RotationTransition>(
        find.descendant(
          of: syncButton,
          matching: find.byType(RotationTransition),
        ),
      );
      expect(settledRotation.turns.value, 0);
    });
  });
}
