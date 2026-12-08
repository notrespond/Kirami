import 'package:bilipure/features/anime/ui/anime_source_display.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cleans bare domains and keeps the first host label', () {
    expect(formatSourceDisplayName('www.jiujiudongman.com'), 'jiujiudongman');
    expect(formatSourceDisplayName('https://www.example.com/'), 'example');
    expect(formatSourceDisplayName('api.ffzyapi.com'), 'ffzyapi');
  });

  test('removes domain and English alias brackets plus marketing suffixes', () {
    expect(formatSourceDisplayName('樱花动漫官网 (dudulu.moe)'), '樱花动漫');
    expect(formatSourceDisplayName('OmoFun动漫 (OmoFun)'), 'OmoFun动漫');
    expect(formatSourceDisplayName('非凡资源 - 在线观看'), '非凡资源');
    expect(formatSourceDisplayName('AGE动漫官方网站'), 'AGE动漫');
  });

  test('keeps normal source names and falls back for blank input', () {
    expect(formatSourceDisplayName('MX动漫'), 'MX动漫');
    expect(formatSourceDisplayName('萌道动漫'), '萌道动漫');
    expect(formatSourceDisplayName('  非凡资源  '), '非凡资源');
    expect(formatSourceDisplayName('量子资源'), '量子资源');
    expect(formatSourceDisplayName('OmoFun动漫视频网'), 'OmoFun');
    expect(formatSourceDisplayName('（粤语）'), '（粤语）');
    expect(formatSourceDisplayName(''), '');
    expect(formatSourceDisplayName('   '), '');
  });
}
