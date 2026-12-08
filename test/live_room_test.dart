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

  test('hides popularity when every source is empty or zero', () {
    final room = LiveRoom.fromJson(
      _roomJson(watchedShow: {'text_small': '0', 'num': 0}, online: 0),
    );
    expect(room.onlineText, isEmpty);
    expect(room.hasOnline, isFalse);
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
}
