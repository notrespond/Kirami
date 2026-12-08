import '../models/anime_item.dart';
import '../models/anime_subject_detail.dart';

/// Parses the public `/pgc/view/web/season` `result` object.
AnimeSubjectDetail parseBiliDetail(
  AnimeItem item,
  Map<String, dynamic> result,
) {
  final rawTitle = _text(result['season_title']).isNotEmpty
      ? _text(result['season_title'])
      : _text(result['title']);
  final title = rawTitle.isEmpty ? item.title : rawTitle;
  final original = _text(result['jp_title']);
  final publish = _map(result['publish']);
  final newEp = _map(result['new_ep']);
  final newEpDesc = _text(newEp['desc']);
  final isFinish = _bool(publish['is_finish']);
  final totalEpisodes = _maps(result['episodes']).length;
  final rating = _map(result['rating']);
  final score = _double(rating['score']);
  final ratingCount = _int(rating['count']);
  final airDate = _text(publish['pub_time_show']);
  final area = _texts(result['areas']).join(' / ');
  final status = isFinish
      ? (totalEpisodes > 0 ? '全$totalEpisodes话 已完结' : '已完结')
      : newEpDesc.isEmpty
      ? '连载中'
      : newEpDesc.contains('连载')
      ? newEpDesc
      : '连载中 · $newEpDesc';
  final cover = _url(_text(result['cover']));
  final relations = <AnimeRelation>[];
  for (final season in _maps(result['seasons'])) {
    final id = _int(season['season_id']);
    if (id <= 0 || id == item.seasonId) continue;
    final seasonTitle = _text(season['season_title']).isNotEmpty
        ? _text(season['season_title'])
        : _text(season['title']);
    relations.add(
      AnimeRelation(
        relationType: '同系列',
        playable: true,
        item: AnimeItem(
          key: 'pgc:$id',
          title: seasonTitle.isEmpty ? '番剧 $id' : seasonTitle,
          coverUrl: _url(_text(season['cover'])),
          detailUrl: 'https://www.bilibili.com/bangumi/play/ss$id',
          seasonId: id,
          source: AnimeCatalogSource.pgc,
        ),
      ),
    );
  }
  return AnimeSubjectDetail(
    id: 'pgc:${item.seasonId}',
    title: title,
    originalTitle: original.isEmpty || original == title ? null : original,
    coverUrl: cover.isEmpty ? item.coverUrl : cover,
    summary: _clean(_text(result['evaluate'])),
    airDate: airDate.isEmpty ? null : airDate,
    statusText: status,
    area: area.isEmpty ? null : area,
    score: score > 0 ? score : null,
    ratingCount: ratingCount > 0 ? ratingCount : null,
    tags: _texts(result['styles']),
    characters: _actors(_text(result['actors'])),
    staffGroups: _staff(_text(result['staff'])),
    relations: relations,
    metadataSource: 'bili_pgc',
  );
}

String _text(Object? value) => value?.toString().trim() ?? '';

Map<String, dynamic> _map(Object? value) => value is Map
    ? {for (final entry in value.entries) entry.key.toString(): entry.value}
    : const {};

List<Map<String, dynamic>> _maps(Object? value) => value is List
    ? [
        for (final entry in value)
          if (entry is Map)
            {for (final item in entry.entries) item.key.toString(): item.value},
      ]
    : const [];

List<String> _texts(Object? value) => value is List
    ? [
        for (final entry in value)
          if (_text(entry).isNotEmpty) _text(entry),
      ]
    : const [];

int _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? 0,
  _ => 0,
};

double _double(Object? value) => switch (value) {
  num v => v.toDouble(),
  String v => double.tryParse(v) ?? 0,
  _ => 0,
};

bool _bool(Object? value) => value == true || value == 1 || value == '1';

String _url(String value) {
  final url = value.trim();
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('http://')) return 'https://${url.substring(7)}';
  return url;
}

String _clean(String value) {
  var text = value.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'<[^>]*>'), ' ');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  return text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}

List<AnimeCharacter> _actors(String raw) {
  final result = <AnimeCharacter>[];
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final text = line.trim();
    if (text.isEmpty) continue;
    final separator = text.indexOf(RegExp(r'[：:]'));
    if (separator < 0) {
      result.add(AnimeCharacter(name: text));
      continue;
    }
    final name = text.substring(0, separator).trim();
    final cv = text.substring(separator + 1).trim();
    if (name.isEmpty) continue;
    result.add(AnimeCharacter(name: name, cvName: cv.isEmpty ? null : cv));
  }
  return result;
}

List<AnimeStaffGroup> _staff(String raw) {
  final grouped = <String, List<String>>{};
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final text = line.trim();
    if (text.isEmpty) continue;
    final separator = text.indexOf(RegExp(r'[：:]'));
    if (separator < 0) continue;
    final role = text.substring(0, separator).trim();
    final names = text
        .substring(separator + 1)
        .split(RegExp(r'[/、,，]+'))
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    if (role.isEmpty || names.isEmpty) continue;
    grouped.putIfAbsent(role, () => []).addAll(names);
  }
  return [
    for (final entry in grouped.entries)
      AnimeStaffGroup(role: entry.key, names: entry.value.toSet().toList()),
  ];
}
