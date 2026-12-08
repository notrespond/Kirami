import 'package:bilipure/features/anime/engine/hls_ad_filter_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

const _header = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-PLAYLIST-TYPE:VOD
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-TARGETDURATION:8
''';

String _segments(String prefix, int count, double seconds) {
  final buffer = StringBuffer();
  for (var index = 0; index < count; index++) {
    buffer.writeln('#EXTINF:$seconds,');
    buffer.writeln('$prefix$index.ts');
  }
  return buffer.toString();
}

void main() {
  final base = Uri.parse('https://cdn.example.com/show/1/2000k/hls/');

  test('removes the observed short middle discontinuity block', () {
    final text = [
      _header,
      '#EXT-X-DISCONTINUITY\n',
      _segments('main-a-', 3, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 5, 3.926),
      '#EXT-X-DISCONTINUITY\n',
      _segments('main-b-', 2, 5.0),
      '#EXT-X-ENDLIST',
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isTrue);
    expect(result.skipped, const Duration(milliseconds: 19630));
    expect(result.knownDuration, const Duration(seconds: 22));
    expect(result.text, contains('main-a-0.ts'));
    expect(result.text, contains('main-b-1.ts'));
    expect(result.text, isNot(contains('ad-0.ts')));
    expect(
      result.text,
      contains('https://cdn.example.com/show/1/2000k/hls/main-a-0.ts'),
    );
    expect(
      result.text,
      contains('https://cdn.example.com/show/1/2000k/hls/main-b-1.ts'),
    );
    expect(result.text, contains('#EXT-X-ENDLIST'));
    expect(RegExp('#EXT-X-DISCONTINUITY').allMatches(result.text).length, 1);
  });

  test('keeps a middle block longer than 30 seconds', () {
    final text = [
      _header,
      _segments('a-', 3, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('b-', 10, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('c-', 3, 4.0),
      '#EXT-X-ENDLIST',
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isFalse);
    expect(result.text, same(text));
    expect(result.skipped, Duration.zero);
    expect(result.knownDuration, const Duration(seconds: 64));
  });

  test('never treats many short content blocks as ads', () {
    final buffer = StringBuffer(_header);
    for (var block = 0; block < 10; block++) {
      buffer.writeln('#EXT-X-DISCONTINUITY');
      for (var segment = 0; segment < 5; segment++) {
        buffer
          ..writeln('#EXTINF:4.0,')
          ..writeln('content-$block-$segment.ts');
      }
    }
    buffer.writeln('#EXT-X-ENDLIST');

    final result = filterMediaPlaylist(buffer.toString(), base);

    expect(result.modified, isFalse);
    expect(result.skipped, Duration.zero);
    expect(result.knownDuration, const Duration(seconds: 200));
  });

  test('keeps the first and last blocks even when short', () {
    final text = [
      _header,
      _segments('first-', 1, 1.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('middle-', 10, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('last-', 1, 1.0),
      '#EXT-X-ENDLIST',
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isFalse);
  });

  test('never touches encrypted playlists', () {
    final text = [
      _header,
      '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"',
      _segments('a-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('b-', 2, 4.0),
      '#EXT-X-ENDLIST',
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isFalse);
    expect(result.text, same(text));
  });

  test('never touches fMP4 playlists', () {
    final text = [
      _header,
      '#EXT-X-MAP:URI="init.mp4"',
      _segments('a-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('b-', 2, 4.0),
      '#EXT-X-ENDLIST',
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isFalse);
  });

  test('never touches live or event playlists', () {
    final text = [
      '#EXTM3U\n',
      '#EXT-X-VERSION:3\n',
      '#EXT-X-PLAYLIST-TYPE:EVENT\n',
      '#EXT-X-TARGETDURATION:8\n',
      _segments('a-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('b-', 2, 4.0),
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isFalse);
  });

  test('never touches a live playlist without an end list', () {
    final text = [
      '#EXTM3U\n',
      '#EXT-X-VERSION:3\n',
      '#EXT-X-TARGETDURATION:8\n',
      _segments('a-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('b-', 2, 4.0),
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isFalse);
  });

  test('completes missing VOD and ENDLIST tags for anime episodes', () {
    final text = [
      '#EXTM3U',
      '#EXT-X-VERSION:3',
      '#EXTINF:4.0,',
      'a.ts',
      '#EXTINF:5.5,',
      'b.ts',
      '',
    ].join('\n');
    final result = filterMediaPlaylist(text, base, assumeVod: true);

    expect(result.modified, isTrue);
    expect(result.text, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
    expect(result.text, contains('#EXT-X-ENDLIST'));
    expect(
      result.text,
      contains('https://cdn.example.com/show/1/2000k/hls/a.ts'),
    );
    expect(result.knownDuration, const Duration(milliseconds: 9500));
  });

  test('keeps ENDLIST when removing an ad block', () {
    final text = [
      _header,
      _segments('a-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 2, 2.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('b-', 2, 4.0),
      '#EXT-X-ENDLIST',
    ].join();
    final result = filterMediaPlaylist(text, base);
    expect(result.modified, isTrue);
    expect(RegExp('#EXT-X-ENDLIST').allMatches(result.text).length, 1);
    expect(result.knownDuration, const Duration(seconds: 16));
  });

  test('returns the original text when the playlist is malformed', () {
    const text = 'not a playlist';
    final result = filterMediaPlaylist(text, base);
    expect(result.modified, isFalse);
    expect(result.text, same(text));
  });

  test('resolves relative and protocol-relative URLs against the playlist', () {
    final text = [
      _header,
      _segments('a-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      _segments('ad-', 2, 4.0),
      '#EXT-X-DISCONTINUITY\n',
      '#EXTINF:4.0,\n',
      '//other.example.com/b.ts\n',
      '#EXT-X-ENDLIST\n',
    ].join();

    final result = filterMediaPlaylist(text, base);

    expect(result.modified, isTrue);
    expect(result.text, contains('https://other.example.com/b.ts'));
  });

  test('rewrites a master playlist and extracts variants', () {
    const master = '''
#EXTM3U
#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=800000,RESOLUTION=1080x608
2000k/hls/mixed.m3u8
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,URI="iframes.m3u8"
''';
    final masterBase = Uri.parse('https://cdn.example.com/show/1/index.m3u8');

    final variants = parseMasterVariants(master, masterBase);
    expect(variants, [
      Uri.parse('https://cdn.example.com/show/1/2000k/hls/mixed.m3u8'),
    ]);

    final rewritten = rewriteMasterPlaylist(
      master,
      masterBase,
      (index) => 'http://127.0.0.1:9999/token/v/$index.m3u8',
    );
    expect(rewritten.variants, variants);
    expect(rewritten.text, contains('http://127.0.0.1:9999/token/v/0.m3u8'));
    expect(
      rewritten.text,
      contains('URI="https://cdn.example.com/show/1/iframes.m3u8"'),
    );
  });
}
