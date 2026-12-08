import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/ui/anime_staff_display.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('animeFeaturedStaffGroups', () {
    test('keeps only the whitelisted core roles with exact matching', () {
      const groups = [
        AnimeStaffGroup(role: '原作', names: ['原作A']),
        AnimeStaffGroup(role: '导演', names: ['导演A']),
        AnimeStaffGroup(role: '监督', names: ['监督A']),
        AnimeStaffGroup(role: '总导演', names: ['总导演A']),
        AnimeStaffGroup(role: '系列构成', names: ['系列构成A']),
        AnimeStaffGroup(role: '脚本', names: ['脚本A']),
        AnimeStaffGroup(role: '人物设定', names: ['人物设定A']),
        AnimeStaffGroup(role: '总作画监督', names: ['总作监A']),
        AnimeStaffGroup(role: '音乐', names: ['音乐A']),
        AnimeStaffGroup(role: '音响监督', names: ['音响监督A']),
        AnimeStaffGroup(role: '动画制作', names: ['动画制作A']),
        AnimeStaffGroup(role: '出品', names: ['出品A']),
        AnimeStaffGroup(role: '作画监督', names: ['作监A']),
        AnimeStaffGroup(role: '原画', names: ['原画A']),
        AnimeStaffGroup(role: '第二原画', names: ['第二原画A']),
        AnimeStaffGroup(role: '动画检查', names: ['动画检查A']),
        AnimeStaffGroup(role: '上色', names: ['上色A']),
        AnimeStaffGroup(role: '背景美术', names: ['背景美术A']),
        AnimeStaffGroup(role: '摄影', names: ['摄影A']),
        AnimeStaffGroup(role: '制作', names: ['制作A']),
      ];

      expect(animeFeaturedStaffGroups(groups).map((group) => group.role), [
        '原作',
        '导演',
        '监督',
        '总导演',
        '系列构成',
        '脚本',
        '人物设定',
        '总作画监督',
        '音乐',
        '音响监督',
        '动画制作',
        '出品',
      ]);
    });

    test('trims role whitespace before matching', () {
      const groups = [
        AnimeStaffGroup(role: ' 导演 ', names: ['导演A']),
      ];
      expect(animeFeaturedStaffGroups(groups), hasLength(1));
    });

    test('keeps Japanese and traditional aliases of core roles', () {
      const groups = [
        AnimeStaffGroup(role: '監督', names: ['監督A']),
        AnimeStaffGroup(role: 'シリーズ構成', names: ['系列构成A']),
        AnimeStaffGroup(role: 'キャラクターデザイン', names: ['人物设定A']),
        AnimeStaffGroup(role: '音楽', names: ['音乐A']),
        AnimeStaffGroup(role: 'アニメーション制作', names: ['动画制作A']),
        AnimeStaffGroup(role: '総作画監督', names: ['总作监A']),
        AnimeStaffGroup(role: '作画監督', names: ['作监A']),
      ];
      expect(animeFeaturedStaffGroups(groups).map((group) => group.role), [
        '監督',
        'シリーズ構成',
        'キャラクターデザイン',
        '音楽',
        'アニメーション制作',
        '総作画監督',
      ]);
    });

    test('returns an empty list for staff without core roles', () {
      const groups = [
        AnimeStaffGroup(role: '原画', names: ['原画A']),
      ];
      expect(animeFeaturedStaffGroups(groups), isEmpty);
    });
  });

  group('animeStaffPreviewText', () {
    test('joins every name when within the preview limit', () {
      const group = AnimeStaffGroup(role: '音乐', names: ['音乐A', '音乐B']);
      expect(animeStaffPreviewText(group), '音乐A / 音乐B');
    });

    test('caps at four names and reports the exact total', () {
      const group = AnimeStaffGroup(
        role: '导演',
        names: ['导演A', '导演B', '导演C', '导演D', '导演E', '导演F'],
      );
      expect(animeStaffPreviewText(group), '导演A / 导演B / 导演C / 导演D 等 6 人');
    });

    test('returns an empty string when the group has no names', () {
      const group = AnimeStaffGroup(role: '脚本', names: []);
      expect(animeStaffPreviewText(group), '');
    });
  });

  group('animeStaffTotalMembers', () {
    test('sums every name across the full list', () {
      const groups = [
        AnimeStaffGroup(role: '导演', names: ['导演A', '导演B']),
        AnimeStaffGroup(role: '原画', names: ['原画A', '原画B', '原画C']),
      ];
      expect(animeStaffTotalMembers(groups), 5);
    });
  });

  group('animeStaffHasCollapsed', () {
    test('is false when all core roles stay within the limit', () {
      const groups = [
        AnimeStaffGroup(role: '导演', names: ['导演A']),
        AnimeStaffGroup(role: '音乐', names: ['音乐A', '音乐B']),
      ];
      expect(animeStaffHasCollapsed(groups), isFalse);
    });

    test('is true when production roles are hidden', () {
      const groups = [
        AnimeStaffGroup(role: '导演', names: ['导演A']),
        AnimeStaffGroup(role: '原画', names: ['原画A']),
      ];
      expect(animeStaffHasCollapsed(groups), isTrue);
    });

    test('is true when a core role exceeds the preview limit', () {
      const groups = [
        AnimeStaffGroup(role: '导演', names: ['导演A', '导演B', '导演C', '导演D', '导演E']),
      ];
      expect(animeStaffHasCollapsed(groups), isTrue);
    });

    test('is false for empty staff', () {
      expect(animeStaffHasCollapsed(const []), isFalse);
    });
  });
}
