import 'package:bilipure/core/storage/image_cache.dart';
import 'package:bilipure/ui/widgets/bili_network_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes URLs and applies avatar/video presets', () {
    expect(
      biliImageUrl(
        '//i0.hdslb.com/bfs/face.jpg',
        preset: BiliImagePreset.avatar,
      ),
      'https://i0.hdslb.com/bfs/face.jpg@160w_160h_1c.webp',
    );
    expect(
      biliImageUrl('http://i0.hdslb.com/bfs/archive.jpg'),
      'https://i0.hdslb.com/bfs/archive.jpg@672w_378h_1c.webp',
    );
  });

  test('uses portrait poster crops and raises resolution on HiDPI', () {
    expect(
      biliImageUrl(
        'https://i0.hdslb.com/bfs/bangumi/poster.jpg',
        preset: BiliImagePreset.bangumiPoster,
      ),
      'https://i0.hdslb.com/bfs/bangumi/poster.jpg@480w_640h_1c.webp',
    );
    expect(
      biliImageUrl(
        'https://i0.hdslb.com/bfs/bangumi/poster.jpg',
        preset: BiliImagePreset.bangumiPoster,
        devicePixelRatio: 2,
      ),
      'https://i0.hdslb.com/bfs/bangumi/poster.jpg@600w_800h_1c.webp',
    );
  });

  test('keeps existing transforms, GIFs and non-Bilibili hosts untouched', () {
    expect(
      biliImageUrl('https://i0.hdslb.com/a.jpg@80w_80h_1c.webp'),
      'https://i0.hdslb.com/a.jpg@80w_80h_1c.webp',
    );
    expect(
      biliImageUrl('https://i0.hdslb.com/a.gif'),
      'https://i0.hdslb.com/a.gif',
    );
    expect(
      biliImageUrl('https://example.com/a.jpg'),
      'https://example.com/a.jpg',
    );
    expect(
      biliImageUrl(
        'https://i0.hdslb.com/a.jpg',
        preset: BiliImagePreset.original,
      ),
      'https://i0.hdslb.com/a.jpg',
    );
  });

  test('keeps plain HTTP for non-Bilibili hosts', () {
    expect(
      biliImageUrl('http://198.51.100.10/pilipala/bgm-img/a.jpg'),
      'http://198.51.100.10/pilipala/bgm-img/a.jpg',
    );
    expect(
      biliImageUrl('http://example.com/a.jpg'),
      'http://example.com/a.jpg',
    );
  });

  test('appends the suffix before query parameters', () {
    expect(
      biliImageUrl(
        'https://i0.hdslb.com/a.jpg?foo=1',
        preset: BiliImagePreset.avatar,
      ),
      'https://i0.hdslb.com/a.jpg@160w_160h_1c.webp?foo=1',
    );
  });

  testWidgets('Bangumi proxy images omit the Bilibili referer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'http://198.51.100.10/pilipala/bgm-img/pic/cover/l/a.jpg',
          memCacheWidth: 100,
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    final resized = image.image as ResizeImage;
    final network = resized.imageProvider as CachedNetworkImageProvider;

    expect(network.headers?.containsKey('Referer'), isFalse);
    expect(network.headers?['User-Agent'], isNotEmpty);
    expect(resized.width, greaterThanOrEqualTo(100));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Bilibili CDN images keep the referer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'https://i0.hdslb.com/bfs/archive/a.jpg',
          memCacheWidth: 100,
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    final resized = image.image as ResizeImage;
    final network = resized.imageProvider as CachedNetworkImageProvider;

    expect(network.headers?['Referer'], 'https://www.bilibili.com/');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('decodeWidth bypasses the DPR multiplier', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'http://198.51.100.10/pilipala/bgm-img/pic/cover/l/a.jpg',
          memCacheWidth: 100,
          decodeWidth: 400,
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    final resized = image.image as ResizeImage;
    expect(resized.width, 400);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('uses the supplied cache manager', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BiliNetworkImage(
          url: 'http://198.51.100.10/pilipala/bgm-img/pic/cover/l/a.jpg',
          memCacheWidth: 100,
          decodeWidth: 400,
          cacheManager: bangumiCoverCacheManager,
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    final resized = image.image as ResizeImage;
    final network = resized.imageProvider as CachedNetworkImageProvider;
    expect(identical(network.cacheManager, bangumiCoverCacheManager), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('derives decode width from finite width and defaults to 360', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'https://i0.hdslb.com/bfs/face/avatar.jpg',
          width: 36,
          preset: BiliImagePreset.avatar,
        ),
      ),
    );
    var resized = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect(resized.width, (36 * 1.25).round());

    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'https://i0.hdslb.com/bfs/archive/tiny.jpg',
          width: 16,
        ),
      ),
    );
    resized = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect(resized.width, (32 * 1.25).round());

    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'https://i0.hdslb.com/bfs/archive/wide.jpg',
          width: 600,
        ),
      ),
    );
    resized = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect(resized.width, (480 * 1.25).round());

    await tester.pumpWidget(
      const MaterialApp(
        home: BiliNetworkImage(
          url: 'https://i0.hdslb.com/bfs/archive/auto.jpg',
        ),
      ),
    );
    resized = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect(resized.width, (360 * 1.25).round());

    await tester.pumpWidget(const SizedBox());
  });
}
