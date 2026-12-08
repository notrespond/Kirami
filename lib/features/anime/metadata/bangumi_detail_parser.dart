import '../models/anime_item.dart';
import '../models/anime_subject_detail.dart';

/// Parses the four public Bangumi endpoints into the unified detail model.
AnimeSubjectDetail parseBangumiDetail({
  required AnimeItem item,
  required Map<String, dynamic> subject,
  Object? characters,
  Object? persons,
  Object? relations,
  required String Function(String url) rewriteImage,
}) {
  final name = _text(subject['name']);
  final nameCn = _text(subject['name_cn']);
  final title = nameCn.isNotEmpty ? nameCn : name;
  final rating = _map(subject['rating']);
  final rawTags = subject['tags'];
  final tags = <({String name, int count})>[];
  if (rawTags is List) {
    for (final entry in rawTags) {
      final map = _map(entry);
      final tag = _text(map['name']);
      if (tag.isEmpty) continue;
      tags.add((name: tag, count: _int(map['count'])));
    }
  }
  tags.sort((a, b) => b.count.compareTo(a.count));
  final buckets = <int, int>{};
  final count = _map(rating['count']);
  for (var score = 1; score <= 10; score++) {
    final value = _int(count['$score']);
    if (value > 0) buckets[score] = value;
  }
  final eps = _firstPositive([
    _int(subject['eps']),
    _int(subject['total_episodes']),
  ]);
  final cover = _firstText([
    _map(subject['images'])['large'],
    _map(subject['images'])['common'],
    _map(subject['images'])['medium'],
  ]);
  final subjectId = _int(subject['id']);
  return AnimeSubjectDetail(
    id: 'bangumi:${subjectId > 0 ? subjectId : item.key.split(':').last}',
    title: title.isEmpty ? item.title : title,
    originalTitle: nameCn.isNotEmpty && name.isNotEmpty && name != nameCn
        ? name
        : null,
    coverUrl: rewriteImage(cover),
    summary: _clean(_text(subject['summary'])),
    airDate: _nullable(_text(subject['date'])),
    statusText: eps > 0 ? '全$eps话' : null,
    area: _nullable(_text(subject['platform'])),
    score: _double(rating['score']) > 0 ? _double(rating['score']) : null,
    ratingCount: _int(rating['total']) > 0 ? _int(rating['total']) : null,
    rank: _int(rating['rank']) > 0 ? _int(rating['rank']) : null,
    scoreBuckets: buckets,
    tags: [for (final tag in tags.take(12)) tag.name],
    characters: _characters(characters, rewriteImage),
    staffGroups: _staff(persons),
    relations: _relations(relations, rewriteImage),
    metadataSource: 'bangumi',
  );
}

List<AnimeCharacter> _characters(
  Object? raw,
  String Function(String) rewriteImage,
) {
  final list = _maps(raw);
  list.sort((a, b) {
    final aLead = _text(a['relation']) == '主角' ? 0 : 1;
    final bLead = _text(b['relation']) == '主角' ? 0 : 1;
    return aLead.compareTo(bLead);
  });
  final result = <AnimeCharacter>[];
  for (final entry in list) {
    final name = _text(entry['name']);
    if (name.isEmpty) continue;
    final id = _int(entry['id']);
    final images = _map(entry['images']);
    final avatar = rewriteImage(
      _firstText([images['medium'], images['grid'], images['small']]),
    );
    var cv = '';
    final actors = entry['actors'];
    if (actors is List) {
      for (final actor in actors) {
        final value = _text(_map(actor)['name']);
        if (value.isNotEmpty) {
          cv = value;
          break;
        }
      }
    }
    final relation = _text(entry['relation']);
    result.add(
      AnimeCharacter(
        id: id > 0 ? id : null,
        name: name,
        role: relation.isEmpty ? null : relation,
        avatarUrl: avatar.isEmpty ? null : avatar,
        cvName: cv.isEmpty ? null : cv,
      ),
    );
    if (result.length >= 16) break;
  }
  return result;
}

List<AnimeStaffGroup> _staff(Object? raw) {
  final grouped = <String, List<String>>{};
  for (final entry in _maps(raw)) {
    final role = _text(entry['relation']);
    final name = _text(entry['name']);
    if (role.isEmpty || name.isEmpty) continue;
    grouped.putIfAbsent(role, () => []).add(name);
  }
  const priority = [
    '导演',
    '監督',
    '监督',
    '系列构成',
    'シリーズ構成',
    '脚本',
    '人物设定',
    'キャラクターデザイン',
    '音乐',
    '音楽',
    '动画制作',
    'アニメーション制作',
  ];
  int rank(String role) {
    final index = priority.indexOf(role);
    return index < 0 ? priority.length : index;
  }

  final entries = grouped.entries.toList()
    ..sort((a, b) {
      final byRole = rank(a.key).compareTo(rank(b.key));
      if (byRole != 0) return byRole;
      return b.value.length.compareTo(a.value.length);
    });
  return [
    for (final entry in entries)
      AnimeStaffGroup(role: entry.key, names: entry.value.toSet().toList()),
  ];
}

List<AnimeRelation> _relations(
  Object? raw,
  String Function(String) rewriteImage,
) {
  final result = <AnimeRelation>[];
  for (final entry in _maps(raw)) {
    final id = _int(entry['id']);
    if (id <= 0) continue;
    final name = _text(entry['name']);
    final nameCn = _text(entry['name_cn']);
    final title = nameCn.isNotEmpty ? nameCn : name;
    if (title.isEmpty) continue;
    // `/v0/subjects/{id}/subjects` has returned both an `images` object and a
    // single `image` string across deployments; accept either shape.
    final images = _map(entry['images']);
    final cover = rewriteImage(
      _firstText([
        images['common'],
        images['medium'],
        images['large'],
        images['small'],
        images['grid'],
        entry['image'],
      ]),
    );
    result.add(
      AnimeRelation(
        relationType: _text(entry['relation']),
        playable: _int(entry['type']) == 2,
        item: AnimeItem(
          key: 'bangumi:$id',
          title: title,
          coverUrl: cover,
          detailUrl: 'https://bgm.tv/subject/$id',
          source: AnimeCatalogSource.bangumi,
        ),
      ),
    );
  }
  result.sort((a, b) {
    if (a.playable == b.playable) return 0;
    return a.playable ? -1 : 1;
  });
  return result;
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

String _firstText(List<Object?> values) {
  for (final value in values) {
    final text = _text(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}

int _firstPositive(List<int> values) {
  for (final value in values) {
    if (value > 0) return value;
  }
  return 0;
}

String? _nullable(String value) => value.isEmpty ? null : value;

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
