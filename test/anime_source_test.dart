import 'dart:convert';

import 'package:bilipure/features/anime/engine/anime_source_store.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _maccmsJson({
  String id = 'maccms-a',
  String name = 'MacCMS 源',
}) => {
  'id': id,
  'name': name,
  'type': 'maccms_json',
  'apiUrl': 'https://api.example.com/api.php/provide/vod/',
  'headers': {'Referer': 'https://api.example.com/'},
  'adFilter': true,
  'latencyMs': 185,
  'status': 'ok',
};

Map<String, dynamic> _htmlJson({
  String id = 'html-b',
  String name = 'HTML 源',
}) => {
  'id': id,
  'name': name,
  'type': 'html_css',
  'baseUrl': 'https://anime.example.com',
  'headers': {'Referer': 'https://anime.example.com/'},
  'search': {
    'url': '/search?wd={keyword}',
    'method': 'GET',
    'list': '.video-list .item',
    'title': 'a.title@text',
    'detailUrl': 'a.title@href',
    'cover': 'img@data-original|src',
  },
  'detail': {
    'roadTabs': '.play-tabs li@text',
    'episodeLists': '.play-lists ul',
    'episodeItem': 'li a',
    'episodeTitle': '@text',
    'episodeUrl': '@href',
  },
  'stream': {'strategy': 'auto_http'},
  'adFilter': false,
  'latencyMs': 310,
};

Map<String, dynamic> _object(Object? value) =>
    Map<String, dynamic>.from(value! as Map);

Matcher _formatError(String message) => throwsA(
  isA<FormatException>().having(
    (error) => error.message,
    'message',
    contains(message),
  ),
);

void main() {
  group('AnimeSource.fromJson', () {
    test('parses a maccms_json source', () {
      final source = AnimeSource.fromJson(_maccmsJson());

      expect(source.id, 'maccms-a');
      expect(source.name, 'MacCMS 源');
      expect(source.type, AnimeSourceType.maccmsJson);
      expect(source.isMaccms, isTrue);
      expect(source.apiUrl, 'https://api.example.com/api.php/provide/vod/');
      expect(source.baseUrl, isEmpty);
      expect(source.headers, {'Referer': 'https://api.example.com/'});
      expect(source.adFilter, isTrue);
      expect(source.latencyMs, 185);
      expect(source.status, 'ok');
      expect(source.search, isNull);
      expect(source.detail, isNull);
      expect(source.stream.strategy, 'auto_http');
      expect(source.isLocalCustom, isFalse);
    });

    test('parses an html_css source with search and detail configs', () {
      final source = AnimeSource.fromJson(_htmlJson());

      expect(source.id, 'html-b');
      expect(source.type, AnimeSourceType.htmlCss);
      expect(source.isMaccms, isFalse);
      expect(source.baseUrl, 'https://anime.example.com');
      expect(source.apiUrl, isEmpty);
      expect(source.adFilter, isFalse);
      expect(source.latencyMs, 310);

      final search = source.search!;
      expect(search.url, '/search?wd={keyword}');
      expect(search.method, 'GET');
      expect(search.list, '.video-list .item');
      expect(search.title, 'a.title@text');
      expect(search.detailUrl, 'a.title@href');
      expect(search.cover, 'img@data-original|src');
      expect(search.postBody, isEmpty);

      final detail = source.detail!;
      expect(detail.roadTabs, '.play-tabs li@text');
      expect(detail.episodeLists, '.play-lists ul');
      expect(detail.episodeItem, 'li a');
      expect(detail.episodeTitle, '@text');
      expect(detail.episodeUrl, '@href');
    });

    test('silently ignores unknown fields at every level', () {
      final json = _htmlJson()
        ..['futureField'] = {'nested': true}
        ..['stream'] = {'strategy': 'auto_http', 'futureStrategy': true};
      json['search'] = {
        ..._object(json['search']),
        'futureSearchField': 'ignored',
      };
      json['detail'] = {
        ..._object(json['detail']),
        'futureDetailField': 'ignored',
      };

      final source = AnimeSource.fromJson(json);

      expect(source.id, 'html-b');
      expect(source.search!.list, '.video-list .item');
      expect(source.detail!.episodeLists, '.play-lists ul');
      expect(source.stream.strategy, 'auto_http');
    });

    test('validates id, name and type', () {
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..remove('id')),
        _formatError('id'),
      );
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..['id'] = 'bad id'),
        _formatError('id'),
      );
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..remove('name')),
        _formatError('name'),
      );
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..['type'] = 'kazumi'),
        _formatError('type'),
      );
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..remove('type')),
        _formatError('type'),
      );
    });

    test('validates type-specific required fields', () {
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..remove('apiUrl')),
        _formatError('apiUrl'),
      );
      expect(
        () => AnimeSource.fromJson(_maccmsJson()..['apiUrl'] = 'not-a-url'),
        _formatError('apiUrl'),
      );
      expect(
        () => AnimeSource.fromJson(_htmlJson()..remove('baseUrl')),
        _formatError('baseUrl'),
      );
      expect(
        () => AnimeSource.fromJson(_htmlJson()..remove('search')),
        _formatError('search'),
      );
      expect(
        () => AnimeSource.fromJson(_htmlJson()..remove('detail')),
        _formatError('detail'),
      );
    });

    test('requires {keyword} in GET search urls', () {
      final noKeyword = _htmlJson();
      noKeyword['search'] = {
        ..._object(noKeyword['search']),
        'url': 'https://anime.example.com/search?wd=fixed',
      };
      expect(() => AnimeSource.fromJson(noKeyword), _formatError('{keyword}'));

      // POST sources may carry the placeholder in the form body instead.
      final post = _htmlJson();
      post['search'] = {
        ..._object(post['search']),
        'url': '/search',
        'method': 'POST',
        'postBody': {'wd': '{keyword}'},
      };
      final source = AnimeSource.fromJson(post);
      expect(source.search!.method, 'POST');
      expect(source.search!.postBody['wd'], '{keyword}');
    });

    test(
      'parses verifySsl and defaults missing values to strict verification',
      () {
        final strict = AnimeSource.fromJson(_maccmsJson());
        expect(strict.verifySsl, isTrue);

        final relaxed = AnimeSource.fromJson(
          _htmlJson()..['verifySsl'] = false,
        );
        expect(relaxed.verifySsl, isFalse);
        expect(relaxed.toJson()['verifySsl'], isFalse);

        final roundTrip = AnimeSource.fromJson(
          Map<String, dynamic>.from(relaxed.toJson()),
        );
        expect(roundTrip.verifySsl, isFalse);
      },
    );

    test('rejects headers containing line breaks', () {
      final json = _maccmsJson()
        ..['headers'] = {'Referer': 'https://example.com/\r\nX-Evil: 1'};

      expect(() => AnimeSource.fromJson(json), _formatError('换行'));
    });
  });

  group('AnimeSourceStore.parseImport', () {
    test('accepts a single source, an array and a sources wrapper', () {
      final single = AnimeSourceStore.parseImport(jsonEncode(_maccmsJson()));
      expect(single, hasLength(1));
      expect(single.single.id, 'maccms-a');
      expect(single.single.isLocalCustom, isTrue);

      final array = AnimeSourceStore.parseImport(
        jsonEncode([
          _maccmsJson(id: 'a', name: '源 A'),
          _htmlJson(id: 'b', name: '源 B'),
        ]),
      );
      expect(array.map((source) => source.id), ['a', 'b']);
      expect(array.map((source) => source.name), ['源 A', '源 B']);
      expect(array.map((source) => source.type), [
        AnimeSourceType.maccmsJson,
        AnimeSourceType.htmlCss,
      ]);

      final wrapper = AnimeSourceStore.parseImport(
        jsonEncode({
          'schemaVersion': 1,
          'sources': [_htmlJson(id: 'c', name: '源 C')],
        }),
      );
      expect(wrapper.single.id, 'c');
      expect(wrapper.single.name, '源 C');
      expect(wrapper.single.isLocalCustom, isTrue);
    });

    test('reports invalid JSON, empty lists and malformed entries', () {
      expect(
        () => AnimeSourceStore.parseImport('not-json'),
        _formatError('JSON'),
      );
      expect(() => AnimeSourceStore.parseImport('[]'), _formatError('没有可导入的源'));
      expect(
        () => AnimeSourceStore.parseImport(
          jsonEncode({
            'sources': [
              {'id': 'broken'},
            ],
          }),
        ),
        _formatError('第 1 条'),
      );
    });
  });

  test('withLatency only replaces the measured latency', () {
    final source = AnimeSource.fromJson(_maccmsJson());
    final timedOut = source.withLatency(AnimeSource.latencyTimeout);

    expect(timedOut.id, source.id);
    expect(timedOut.name, source.name);
    expect(timedOut.apiUrl, source.apiUrl);
    expect(timedOut.headers, source.headers);
    expect(timedOut.adFilter, source.adFilter);
    expect(timedOut.verifySsl, source.verifySsl);
    expect(timedOut.latencyMs, AnimeSource.latencyTimeout);
  });
}
