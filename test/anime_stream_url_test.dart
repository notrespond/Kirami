import 'package:bilipure/features/anime/engine/stream_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveHttpUrl 同域 http 升级', () {
    final base = Uri.parse('https://www.agedm.io/');

    test('同域绝对 http 链接升到 https（agedm 详情页形态）', () {
      expect(
        resolveHttpUrl(base, 'http://www.agedm.io/detail/20000001'),
        'https://www.agedm.io/detail/20000001',
      );
    });

    test('升级时保留 query 与 fragment', () {
      expect(
        resolveHttpUrl(base, 'http://www.agedm.io/play/1?from=list#t=10'),
        'https://www.agedm.io/play/1?from=list#t=10',
      );
    });

    test('显式的 80 端口在升级后去掉', () {
      expect(
        resolveHttpUrl(base, 'http://www.agedm.io:80/detail/1'),
        'https://www.agedm.io/detail/1',
      );
    });

    test('跨域 http 链接保持原样', () {
      expect(
        resolveHttpUrl(base, 'http://cdn.other.com/video/1.m3u8'),
        'http://cdn.other.com/video/1.m3u8',
      );
    });

    test('base 为 http 时不升级', () {
      expect(
        resolveHttpUrl(
          Uri.parse('http://www.agedm.io/'),
          'http://www.agedm.io/detail/1',
        ),
        'http://www.agedm.io/detail/1',
      );
    });

    test('相对链接按 https base 解析', () {
      expect(
        resolveHttpUrl(base, '/play/20000001/2/1'),
        'https://www.agedm.io/play/20000001/2/1',
      );
    });

    test('非 http(s) 协议返回 null', () {
      expect(resolveHttpUrl(base, 'javascript:void(0)'), isNull);
      expect(resolveHttpUrl(base, 'mailto:a@b.c'), isNull);
    });
  });
}
