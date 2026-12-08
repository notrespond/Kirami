import 'package:bilipure/core/search/search_direct.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('recognizes direct video, bangumi, live and up targets', () {
    final bv = SearchDirectTarget.parse('BV1GJ411x7h7');
    expect(bv?.kind, SearchDirectKind.video);
    expect(bv?.value, 'BV1GJ411x7h7');

    final av = SearchDirectTarget.parse('av12345');
    expect(av?.kind, SearchDirectKind.video);
    expect(av?.value, '12345');

    expect(SearchDirectTarget.parse('ss123')?.kind, SearchDirectKind.bangumi);
    expect(SearchDirectTarget.parse('ep456')?.kind, SearchDirectKind.bangumi);
    expect(
      SearchDirectTarget.parse('https://live.bilibili.com/987')?.kind,
      SearchDirectKind.live,
    );
    expect(SearchDirectTarget.parse('uid:10001')?.kind, SearchDirectKind.user);
    expect(
      SearchDirectTarget.parse('https://b23.tv/abc')?.kind,
      SearchDirectKind.shortLink,
    );
    expect(SearchDirectTarget.parse('普通搜索词'), isNull);
  });
}
