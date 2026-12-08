import 'package:bilipure/core/content/source_display_name.dart';
import 'package:bilipure/core/content/vod_cover.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('relative VOD covers resolve against the source origin', () {
    expect(
      resolveVodCoverUrl(
        '/upload/cover.jpg',
        'https://www.example.com/api.php',
      ),
      'https://www.example.com/upload/cover.jpg',
    );
    expect(
      resolveVodCoverUrl('upload/cover.jpg', 'https://www.example.com/vod/'),
      'https://www.example.com/vod/upload/cover.jpg',
    );
    expect(
      resolveVodCoverUrl(r'https:\/\/img.example.com\/a.jpg', null),
      'https://img.example.com/a.jpg',
    );
    expect(
      resolveVodCoverUrl('//img.example.com/a.jpg', null),
      'https://img.example.com/a.jpg',
    );
    expect(
      resolveVodCoverUrl('https://img.example.com/a.jpg', null),
      'https://img.example.com/a.jpg',
    );
    expect(resolveVodCoverUrl('', 'https://www.example.com'), '');
    expect(resolveVodCoverUrl(null, null), '');
  });

  test('promotional source subtitles are removed', () {
    expect(formatSourceDisplayName('番茄动漫 二次元的异世界之旅'), '番茄动漫');
    expect(formatSourceDisplayName('MX动漫 备用线路'), 'MX动漫');
    expect(formatSourceDisplayName('OmoFun 动漫'), 'OmoFun 动漫');
  });
}
