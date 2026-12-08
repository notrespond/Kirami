import 'package:bilipure/core/content/content_text.dart';
import 'package:bilipure/models/download_task.dart';
import 'package:bilipure/models/history_entry.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/models/watch_later_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('watch later', () {
    test('parses API payload and clamps progress', () {
      final item = WatchLaterItem.fromJson({
        'aid': 170001,
        'bvid': 'BV1xx411c7mD',
        'title': '稍后 <em>再看</em>',
        'pic': '//i0.hdslb.com/cover.jpg',
        'owner': {'name': 'UP 主'},
        'duration': 600,
        'progress': 700,
        'stat': {'view': 12345},
      });

      expect(item.aid, 170001);
      expect(item.bvid, 'BV1xx411c7mD');
      expect(item.title, '稍后 再看');
      expect(item.coverUrl, startsWith('https://'));
      expect(item.ownerName, 'UP 主');
      expect(item.duration, const Duration(minutes: 10));
      expect(item.progress, const Duration(minutes: 10));
      expect(item.viewCount, 12345);
      expect(item.isPlayable, isTrue);
    });
  });

  group('history entry', () {
    test('only resumes unfinished videos before the end', () {
      expect(resumeSeconds(Duration.zero, const Duration(minutes: 3)), isNull);
      expect(
        resumeSeconds(
          const Duration(minutes: 1),
          const Duration(minutes: 3),
          completed: true,
        ),
        isNull,
      );
      expect(
        resumeSeconds(const Duration(minutes: 3), const Duration(minutes: 3)),
        isNull,
      );
      expect(
        resumeSeconds(const Duration(minutes: 1), const Duration(minutes: 3)),
        60,
      );
    });

    test('round-trips through JSON and keeps completion', () {
      final entry = HistoryEntry(
        bvid: 'BV1xx411c7mD',
        aid: 1,
        title: '历史视频',
        coverUrl: 'https://example.com/c.jpg',
        ownerName: 'UP',
        duration: const Duration(minutes: 4),
        position: const Duration(minutes: 2),
        qualityLabel: '1080P',
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        completed: true,
      );

      final restored = HistoryEntry.fromJson(entry.toJson());
      expect(restored.bvid, entry.bvid);
      expect(restored.aid, entry.aid);
      expect(restored.duration, entry.duration);
      expect(restored.position, entry.position);
      expect(restored.qualityLabel, '1080P');
      expect(restored.updatedAt, entry.updatedAt);
      expect(restored.completed, isTrue);
      expect(restored.progress, 0.5);
    });

    test('unknown duration has zero progress', () {
      final entry = HistoryEntry(
        bvid: 'BV1',
        aid: 0,
        title: 't',
        coverUrl: '',
        ownerName: '',
        duration: Duration.zero,
        position: Duration.zero,
        qualityLabel: '',
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        completed: false,
      );
      expect(entry.progress, 0);
    });
  });

  group('download task', () {
    final created = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    DownloadTask task({DownloadStatus status = DownloadStatus.downloading}) =>
        DownloadTask(
          id: 'BV1_80',
          bvid: 'BV1xx411c7mD',
          aid: 1,
          title: '离线视频',
          coverUrl: 'https://example.com/c.jpg',
          ownerName: 'UP',
          qualityLabel: '1080P',
          codec: 'AVC',
          estimatedBytes: 100 * 1024 * 1024,
          downloadedBytes: 50 * 1024 * 1024,
          status: status,
          videoPath: r'C:\cache\video.m4s',
          audioPath: r'C:\cache\audio.m4s',
          createdAt: created,
        );

    test('round-trips through JSON', () {
      final restored = DownloadTask.fromJson(task().toJson());
      expect(restored.id, 'BV1_80');
      expect(restored.bvid, 'BV1xx411c7mD');
      expect(restored.aid, 1);
      expect(restored.status, DownloadStatus.downloading);
      expect(restored.estimatedBytes, 100 * 1024 * 1024);
      expect(restored.downloadedBytes, 50 * 1024 * 1024);
      expect(restored.videoPath, r'C:\cache\video.m4s');
      expect(restored.audioPath, r'C:\cache\audio.m4s');
      expect(restored.createdAt, created);
      expect(restored.progress, closeTo(0.5, 0.001));
    });

    test('labels quality, codec and size', () {
      expect(downloadQualityLabel(120), '4K 120帧');
      expect(downloadQualityLabel(80), '1080P');
      expect(downloadQualityLabel(16), '360P');
      expect(downloadCodecLabel('hev1.1.6'), 'HEVC');
      expect(downloadCodecLabel('av01.0.08M'), 'AV1');
      expect(downloadCodecLabel('avc1.640032'), 'AVC');
      expect(task().sizeText, '50.0 MB');
      expect(
        task(status: DownloadStatus.failed).copyWith(clearError: true).error,
        isNull,
      );
    });
  });

  group('profile', () {
    test('parses card payload with fallbacks', () {
      final info = ProfileInfo.fromCard({
        'card': {
          'mid': '42',
          'name': '<em>UP</em>',
          'face': '//i0.hdslb.com/face.jpg',
          'sign': '签名',
          'level_info': {'current_level': 6},
          'vip': {'vipStatus': 1, 'vipType': 2},
          'attention': 99,
        },
        'following': true,
        'follower': 1234,
        'like_num': 5678,
        'archive_count': 90,
        'ip_location': '上海',
      });

      expect(info.mid, 42);
      expect(info.name, 'UP');
      expect(info.face, startsWith('https://'));
      expect(info.level, 6);
      expect(info.isVip, isTrue);
      expect(info.vipLabel, '年度大会员');
      expect(info.following, isTrue);
      expect(info.followingCount, 99);
      expect(info.follower, 1234);
      expect(info.likeCount, 5678);
      expect(info.archiveCount, 90);
      expect(info.ipLocation, '上海');
    });

    test('favorite folders and user search parse ids', () {
      final folder = ProfileFavoriteFolder.fromJson({
        'id': 7,
        'title': '默认收藏夹',
        'media_count': 3,
        'cover': '//i0.hdslb.com/folder.jpg',
        'attr': 1,
      });
      expect(folder.id, 7);
      expect(folder.count, 3);
      expect(folder.isPrivate, isTrue);
      expect(folder.isDefault, isTrue);

      final publicCustom = ProfileFavoriteFolder.fromJson({
        'id': 8,
        'mid': 2,
        'title': '公开自定义',
        'media_count': 1,
        'attr': 2,
      });
      expect(publicCustom.mid, 2);
      expect(publicCustom.isPrivate, isFalse);
      expect(publicCustom.isDefault, isFalse);

      final privateCustom = ProfileFavoriteFolder.fromJson({
        'id': 9,
        'title': '私密自定义',
        'media_count': 1,
        'attr': 3,
      });
      expect(privateCustom.isPrivate, isTrue);
      expect(privateCustom.isDefault, isFalse);

      final user = ProfileUserSearchItem.fromJson({
        'mid': '100',
        'uname': '搜索 UP',
        'upic': '//i0.hdslb.com/u.jpg',
        'usign': '签名',
      });
      expect(user.mid, 100);
      expect(user.name, '搜索 UP');
      expect(user.face, startsWith('https://'));
    });
  });

  group('update manifest', () {
    test('compares versions numerically', () {
      expect(isNewerVersion('0.2.0', '0.1.9'), isTrue);
      expect(isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(isNewerVersion('1.0.1', '1.0'), isTrue);
      expect(isNewerVersion('0.9.9', '1.0.0'), isFalse);
    });

    test('validates HTTPS urls only', () {
      expect(isValidUpdateUrl('https://example.com/app.exe'), isTrue);
      expect(isValidUpdateUrl('http://example.com/app.exe'), isFalse);
      expect(isValidUpdateUrl('file:///app.exe'), isFalse);
      expect(isValidUpdateUrl('not a url'), isFalse);
    });

    test('parses notes and latest release', () {
      final manifest = UpdateManifest.fromJson({
        'latest': {
          'version': '0.2.0',
          'date': '2026-11-19',
          'notes': ['修复问题', '新增功能'],
          'downloadUrl': 'https://example.com/BiliPure.exe',
          'sha256': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          'channel': 'stable',
        },
      });
      expect(manifest.latest.version, '0.2.0');
      expect(manifest.latest.notes, ['修复问题', '新增功能']);
      expect(manifest.releases, isEmpty);
    });

    test('accepts newline separated notes', () {
      final release = UpdateRelease.fromJson({
        'version': '1.0.0',
        'notes': '第一行\n\n第二行\n',
      });
      expect(release.notes, ['第一行', '第二行']);
    });
  });
}
