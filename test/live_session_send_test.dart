import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeLiveService extends BiliLiveService {
  _FakeLiveService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final calls = <({int roomId, String message, int dmType})>[];
  LiveEmoteCatalog catalog = const LiveEmoteCatalog();

  @override
  Future<LiveDanmakuSendResult> sendDanmaku({
    required int roomId,
    required String message,
    int dmType = 0,
  }) async {
    calls.add((roomId: roomId, message: message, dmType: dmType));
    return const LiveDanmakuSendResult(rnd: 1700000000);
  }

  @override
  Future<LiveEmoteCatalog> liveEmotes(int roomId) async => catalog;
}

const _room = LiveRoom(
  roomId: 12345,
  uid: 1,
  title: '测试直播间',
  coverUrl: '',
  ownerName: '主播',
  ownerFace: '',
  areaName: 'CS2',
  parentAreaName: '网游',
  areaId: 86,
  parentAreaId: 2,
  online: 0,
  live: true,
);

const _inlineItem = LiveEmoteItem(
  id: 1,
  emoji: '[赞]',
  descript: '[赞]',
  emoticonUnique: 'emoji_1',
  url: 'https://i0.hdslb.com/bfs/live/emoji.png',
  width: 20,
  height: 20,
  perm: 1,
  unlockNeedGift: 0,
  unlockNeedLevel: 0,
  unlockShowText: '',
  identity: 0,
  isDynamic: false,
  bulgeDisplay: 0,
  inPlayerArea: 1,
  valueType: 0,
);

const _stickerItem = LiveEmoteItem(
  id: 2,
  emoji: '好耶',
  descript: '好耶',
  emoticonUnique: 'official_120',
  url: 'https://i0.hdslb.com/bfs/live/official.png',
  width: 160,
  height: 160,
  perm: 1,
  unlockNeedGift: 0,
  unlockNeedLevel: 0,
  unlockShowText: '',
  identity: 0,
  isDynamic: true,
  bulgeDisplay: 0,
  inPlayerArea: 1,
  valueType: 0,
);

const _lockedItem = LiveEmoteItem(
  id: 3,
  emoji: '桀桀桀',
  descript: '桀桀桀',
  emoticonUnique: 'room_12345_1',
  url: 'https://i0.hdslb.com/bfs/live/locked.png',
  width: 162,
  height: 162,
  perm: 0,
  unlockNeedGift: 31164,
  unlockNeedLevel: 1,
  unlockShowText: '粉丝团',
  identity: 1,
  isDynamic: true,
  bulgeDisplay: 1,
  inPlayerArea: 1,
  valueType: 0,
  isRoomExclusive: true,
);

void main() {
  test('live session sends text dm_type 0 and echoes inline emoji', () async {
    final service = _FakeLiveService()
      ..catalog = const LiveEmoteCatalog(
        packages: [
          LiveEmotePackage(
            id: 1,
            name: '通用表情',
            type: 1,
            coverUrl: 'https://i0.hdslb.com/bfs/live/common.png',
            emotes: [_inlineItem],
            perm: 1,
            description: '',
            isRoomExclusive: false,
          ),
        ],
      );
    final session = LiveSession(service: service);
    addTearDown(() {
      session.dispose();
      service.client.close();
    });
    session
      ..selfName = '我'
      ..room = _room;
    await session.reloadLiveEmotes();
    await session.sendDanmaku('好[赞]');

    expect(service.calls.single.roomId, 12345);
    expect(service.calls.single.message, '好[赞]');
    expect(service.calls.single.dmType, 0);
    expect(session.chatMessages, hasLength(1));
    final message = session.chatMessages.single;
    expect(message.text, '好[赞]');
    expect(message.emotes['[赞]']?.url, 'https://i0.hdslb.com/bfs/live/emoji.png');
    expect(message.sentFromMe, isTrue);
  });

  test('live session sends sticker dm_type 1 with unique and image echo', () async {
    final service = _FakeLiveService();
    final session = LiveSession(service: service);
    addTearDown(() {
      session.dispose();
      service.client.close();
    });
    session.room = _room;
    await session.sendLiveEmote(_stickerItem);

    expect(service.calls.single.message, 'official_120');
    expect(service.calls.single.dmType, 1);
    expect(session.chatMessages, hasLength(1));
    final message = session.chatMessages.single;
    expect(message.emoticonUnique, 'official_120');
    expect(
      message.stickerEmote?.url,
      'https://i0.hdslb.com/bfs/live/official.png',
    );
    expect(message.sentFromMe, isTrue);
  });

  test('live session rejects locked emote before calling the API', () async {
    final service = _FakeLiveService();
    final session = LiveSession(service: service);
    addTearDown(() {
      session.dispose();
      service.client.close();
    });
    session.room = _room;

    await expectLater(
      session.sendLiveEmote(_lockedItem),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '需粉丝团解锁',
        ),
      ),
    );
    expect(service.calls, isEmpty);
    expect(session.chatMessages, isEmpty);
  });
}
