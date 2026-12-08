import 'package:bilipure/core/content/bangumi_image_helper.dart';
import 'package:bilipure/features/anime/metadata/bangumi_character_parser.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sanitizeBangumiText', () {
    test('safely removes BBCode and HTML tags while keeping visible text', () {
      const raw =
          '[b]芙莉莲[/b]<br>[mask]魔法使[/mask] &amp; [url=https://bgm.tv]官网[/url]';
      expect(sanitizeBangumiText(raw), '芙莉莲\n魔法使 & 官网');
    });
  });

  group('parseBangumiCharacterDetail', () {
    test('parses aliases, existing attributes and skips missing fields', () {
      final detail = parseBangumiCharacterDetail(
        character: {
          'id': 86246,
          'name': 'フリーレン',
          'gender': 'female',
          'blood_type': 0,
          'birth_year': 0,
          'birth_mon': 0,
          'birth_day': 0,
          'summary': '[b]活了千年以上的精灵魔法使[/b]。[spoiler]喜欢收集魔法[/spoiler]',
          'images': {
            'large': 'https://lain.bgm.tv/pic/crt/l/b5/b6/86246.jpg',
            'medium': 'https://lain.bgm.tv/pic/crt/m/b5/b6/86246.jpg',
          },
          'infobox': [
            {'key': '简体中文名', 'value': '芙莉莲'},
            {
              'key': '别名',
              'value': [
                {'k': '英文名', 'v': 'Frieren'},
                {'k': '昵称', 'v': '葬送的芙莉莲'},
              ],
            },
            {'key': '性别', 'value': '女'},
            {'key': '身高', 'value': '160cm'},
          ],
        },
        persons: [
          {
            'id': 7575,
            'name': '种崎敦美',
            'subject_name_cn': '葬送的芙莉莲',
            'images': {'medium': 'https://lain.bgm.tv/pic/crt/m/7575.jpg'},
          },
        ],
        subjects: [
          {
            'id': 400602,
            'name': '葬送のフリーレン',
            'name_cn': '葬送的芙莉莲',
            'type': 2,
            'staff': '主角',
            'image': 'https://lain.bgm.tv/pic/cover/l/400602.jpg',
          },
          {
            'id': 250372,
            'name': '雀魂麻将',
            'type': 4,
            'staff': '客串',
            'image': 'https://lain.bgm.tv/pic/cover/l/250372.jpg',
          },
        ],
        fallback: const AnimeCharacter(
          id: 86246,
          name: 'フリーレン',
          role: '主角',
        ),
        rewriteCover: (u) =>
            BangumiImageHelper.formatCoverUrl(u, imageBaseUrl: 'http://px/img'),
        rewriteAsset: (u) =>
            BangumiImageHelper.formatAssetUrl(u, imageBaseUrl: 'http://px/img'),
      );

      expect(detail.id, 86246);
      expect(detail.localizedName, '芙莉莲');
      expect(detail.displayName, '芙莉莲');
      expect(detail.aliases, ['Frieren', '葬送的芙莉莲']);
      expect(detail.summary, '活了千年以上的精灵魔法使。喜欢收集魔法');
      expect(detail.portraitUrl, 'http://px/img/pic/crt/l/b5/b6/86246.jpg');
      // Only present fields (`性别`, `身高`) exist; `生日`/`体重`/`血型` are omitted.
      expect(
        detail.attributes.map((a) => '${a.label}:${a.value}'),
        ['性别:女', '身高:160cm'],
      );
      expect(detail.actors.single.name, '种崎敦美');
      expect(
        detail.actors.single.avatarUrl,
        'http://px/img/pic/crt/m/7575.jpg',
      );
      expect(detail.appearances.length, 2);
      expect(detail.appearances.first.playable, isTrue);
      expect(
        detail.appearances.first.item.coverUrl,
        'http://px/img/r/400/pic/cover/l/400602.jpg',
      );
      expect(detail.appearances.last.playable, isFalse);
    });
  });
}
