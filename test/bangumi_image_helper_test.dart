import 'package:bilipure/core/content/bangumi_image_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const proxy = 'http://198.51.100.10/pilipala/bgm-img';
  const httpsProxy = 'https://img.example/bgm';

  test('rewrites small cover variants to the large source and /r/width/', () {
    for (final variant in ['c', 'm', 's', 'g']) {
      expect(
        BangumiImageHelper.formatCoverUrl(
          'http://lain.bgm.tv/pic/cover/$variant/13/c5/a.jpg',
          width: 400,
          imageBaseUrl: proxy,
        ),
        '$proxy/r/400/pic/cover/l/13/c5/a.jpg',
      );
    }
  });

  test('keeps the configured proxy scheme (IP + HTTP)', () {
    expect(
      BangumiImageHelper.formatCoverUrl(
        'https://lain.bgm.tv/pic/cover/l/a.jpg',
        width: 400,
        imageBaseUrl: proxy,
      ),
      '$proxy/r/400/pic/cover/l/a.jpg',
    );
    expect(
      BangumiImageHelper.formatCoverUrl(
        'http://lain.bgm.tv/pic/cover/l/a.jpg',
        width: 600,
        imageBaseUrl: proxy,
      ),
      '$proxy/r/600/pic/cover/l/a.jpg',
    );
  });

  test('upgrades the lain source when no proxy is configured', () {
    expect(
      BangumiImageHelper.formatCoverUrl(
        'http://lain.bgm.tv/pic/cover/m/a.jpg',
        width: 400,
      ),
      'https://lain.bgm.tv/r/400/pic/cover/l/a.jpg',
    );
  });

  test('is idempotent for URLs that already contain /r/', () {
    const already = '$proxy/r/400/pic/cover/l/a.jpg';
    expect(
      BangumiImageHelper.formatCoverUrl(
        already,
        width: 400,
        imageBaseUrl: proxy,
      ),
      already,
    );
    expect(
      BangumiImageHelper.formatCoverUrl(
        already,
        width: 600,
        imageBaseUrl: proxy,
      ),
      already,
    );
  });

  test('stripResize removes the /r/ prefix for the fallback URL', () {
    expect(
      BangumiImageHelper.formatCoverUrl(
        '$proxy/r/400/pic/cover/c/a.jpg?x=1',
        width: 0,
        imageBaseUrl: proxy,
        stripResize: true,
      ),
      '$proxy/pic/cover/l/a.jpg?x=1',
    );
  });

  test('preserves query parameters and trailing base slashes', () {
    expect(
      BangumiImageHelper.formatCoverUrl(
        'https://lain.bgm.tv/pic/cover/l/a.jpg?r=1',
        width: 400,
        imageBaseUrl: '$httpsProxy/',
      ),
      'https://img.example/bgm/r/400/pic/cover/l/a.jpg?r=1',
    );
  });

  test('returns non-Bangumi URLs unchanged', () {
    expect(
      BangumiImageHelper.formatCoverUrl(
        'https://i0.hdslb.com/bfs/archive/a.jpg',
        width: 400,
        imageBaseUrl: proxy,
      ),
      'https://i0.hdslb.com/bfs/archive/a.jpg',
    );
    expect(
      BangumiImageHelper.formatCoverUrl(
        'https://cdn.example/other/a.jpg',
        width: 400,
        imageBaseUrl: proxy,
      ),
      'https://cdn.example/other/a.jpg',
    );
  });

  test('detects cover URLs for the Bangumi image widget', () {
    expect(
      BangumiImageHelper.isBangumiCover(
        'https://lain.bgm.tv/pic/cover/l/a.jpg',
        imageBaseUrl: proxy,
      ),
      isTrue,
    );
    expect(
      BangumiImageHelper.isBangumiCover(
        '$proxy/pic/cover/l/a.jpg',
        imageBaseUrl: proxy,
      ),
      isTrue,
    );
    expect(
      BangumiImageHelper.isBangumiCover(
        'https://i0.hdslb.com/bfs/archive/a.jpg',
        imageBaseUrl: proxy,
      ),
      isFalse,
    );
  });

  test('normalizes protocol-relative covers', () {
    expect(
      BangumiImageHelper.formatCoverUrl(
        '//lain.bgm.tv/pic/cover/l/a.jpg',
        width: 400,
        imageBaseUrl: proxy,
      ),
      '$proxy/r/400/pic/cover/l/a.jpg',
    );
  });

  test('formatAssetUrl rewrites /pic/crt/ portraits to configured proxy', () {
    expect(
      BangumiImageHelper.formatAssetUrl(
        'https://lain.bgm.tv/pic/crt/l/b5/b6/86246.jpg',
        imageBaseUrl: proxy,
      ),
      '$proxy/pic/crt/l/b5/b6/86246.jpg',
    );
    expect(
      BangumiImageHelper.formatAssetUrl(
        '//lain.bgm.tv/pic/crt/m/7575.jpg?r=1',
      ),
      'https://lain.bgm.tv/pic/crt/m/7575.jpg?r=1',
    );
  });
}
