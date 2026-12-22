import 'package:bilipure/models/live_room.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _roomJson({Object? watchedShow, int online = 0}) => {
  'roomid': 1,
  'uid': 2,
  'title': '直播间',
  'cover': '//i0.hdslb.com/live.jpg',
  'uname': '主播',
  'face': '',
  'area_name': '虚拟主播',
  'parent_area_name': '虚拟主播',
  'area_id': 9,
  'parent_area_id': 9,
  'live_status': 1,
  'online': online,
  'watched_show': ?watchedShow,
};

void main() {
  test('prefers watched_show.text_small for popularity', () {
    final room = LiveRoom.fromJson(
      _roomJson(watchedShow: {'text_small': '12.3万', 'num': 123000}, online: 0),
    );
    expect(room.onlineText, '12.3万');
    expect(room.hasOnline, isTrue);
  });

  test('falls back to watched_show.num when text_small is zero', () {
    final room = LiveRoom.fromJson(
      _roomJson(watchedShow: {'text_small': '0', 'num': 82900}, online: 0),
    );
    expect(room.onlineText, '8.3万');
    expect(room.hasOnline, isTrue);
  });

  test('falls back to the legacy online field', () {
    final room = LiveRoom.fromJson(_roomJson(online: 4321));
    expect(room.onlineText, '4321');
    expect(room.hasOnline, isTrue);
  });

  test('hides watched/popularity when every source is empty or zero', () {
    final room = LiveRoom.fromJson(
      _roomJson(watchedShow: {'text_small': '0', 'num': 0}, online: 0),
    );
    expect(room.onlineText, isEmpty);
    expect(room.hasOnline, isFalse);
    expect(room.watchedText, isEmpty);
    expect(room.hasCardMetric, isFalse);
  });

  test('watched_show is cumulative watched, never legacy online popularity', () {
    final room = LiveRoom.fromJson(
      _roomJson(
        watchedShow: {'text_small': '18.9万', 'num': 189367},
        online: 1053391,
      ),
    );
    expect(room.online, 1053391);
    expect(room.watchedText, '18.9万');
    expect(room.cardMetricText, '18.9万');
    expect(room.cardMetricSuffix, '人看过');

    // Without watched_show the card falls back to popularity, labelled 人气
    // rather than a misleading online/watched label.
    final popularityOnly = LiveRoom.fromJson(_roomJson(online: 1053391));
    expect(popularityOnly.watchedText, isEmpty);
    expect(popularityOnly.cardMetricText, '105.3万');
    expect(popularityOnly.cardMetricSuffix, '人气');
  });

  test('rooms built outside the list parser fall back to online', () {
    const room = LiveRoom(
      roomId: 1,
      uid: 2,
      title: '直播间',
      coverUrl: '',
      ownerName: '主播',
      ownerFace: '',
      areaName: '',
      areaId: 0,
      parentAreaId: 0,
      online: 0,
      live: true,
    );
    expect(room.hasOnline, isFalse);
  });

  test('prefers v2 area fields over legacy GetWebList area_name', () {
    final roomV2 = LiveRoom.fromJson({
      'room_id': 77,
      'uid': 88,
      'title': 'CS2 排位',
      'room_cover': '//i0.hdslb.com/room_cover.jpg',
      'cover_from_user': '0',
      'uname': 'CS主播',
      'face': '//i0.hdslb.com/face.jpg',
      'area_name': '手游直播',
      'area_v2_name': 'CS2',
      'area_name_v2': 'FPS',
      'parent_area_name': '手游',
      'area_v2_parent_name': '网游',
      'area_id': 0,
      'area_v2_id': 86,
      'parent_area_id': 0,
      'area_v2_parent_id': 2,
      'text_small': '1.2万',
      'live_status': 1,
    });
    expect(roomV2.areaName, 'CS2');
    expect(roomV2.parentAreaName, '网游');
    expect(roomV2.areaId, 86);
    expect(roomV2.parentAreaId, 2);
    expect(roomV2.coverUrl, 'https://i0.hdslb.com/room_cover.jpg');
    expect(roomV2.onlineText, '1.2万');

    final roomNameV2 = LiveRoom.fromJson({
      'room_id': 78,
      'uid': 89,
      'title': '瓦罗兰特',
      'cover_from_user': '0',
      'cover': '//i0.hdslb.com/cover.jpg',
      'uname': '瓦主播',
      'face': '',
      'area_name': '手游直播',
      'area_name_v2': '无畏契约',
      'parent_area_name_v2': '网游',
      'text_small': '0',
      'online': 560,
      'live_status': 1,
    });
    expect(roomNameV2.areaName, '无畏契约');
    expect(roomNameV2.parentAreaName, '网游');
    expect(roomNameV2.coverUrl, 'https://i0.hdslb.com/cover.jpg');
    expect(roomNameV2.onlineText, '560');
  });

  test('falls back to area_name when v2 fields are absent or blank', () {
    final room = LiveRoom.fromJson({
      'roomid': 90,
      'uid': 91,
      'title': '老接口',
      'cover_from_user': '//i0.hdslb.com/user.jpg',
      'uname': '主播',
      'face': '',
      'area_v2_name': '   ',
      'area_name_v2': '',
      'area_name': '英雄联盟',
      'parent_name': '网游',
      'live_status': 1,
    });
    expect(room.areaName, '英雄联盟');
    expect(room.parentAreaName, '网游');
    expect(room.coverUrl, 'https://i0.hdslb.com/user.jpg');
  });
}
