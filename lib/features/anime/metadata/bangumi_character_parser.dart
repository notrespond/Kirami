import '../models/anime_item.dart';
import '../models/anime_subject_detail.dart';
import '../models/bangumi_character_detail.dart';

/// Safely strips Bangumi BBCode tags and HTML entities into readable plain text.
/// Never emits raw markup or embeds external scripts/links.
String sanitizeBangumiText(String raw) {
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'<[^>]*>'), ' ');

  // Preserve inner visible text for `[url=...]label[/url]` and simple BBCode.
  text = text.replaceAllMapped(
    RegExp(r'\[url=([^\]]+)\](.*?)\[/url\]', caseSensitive: false, dotAll: true),
    (m) {
      final inner = (m.group(2) ?? '').trim();
      return inner.isNotEmpty ? inner : (m.group(1) ?? '').trim();
    },
  );
  text = text.replaceAll(
    RegExp(
      r'\[/?(?:b|i|u|s|mask|spoiler|quote|code|size|color|align|url|img)(?:=[^\]]*)?\]',
      caseSensitive: false,
    ),
    '',
  );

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

/// Parses Bangumi `/v0/characters/{id}` + `/persons` + `/subjects` payloads.
///
/// Only fields actually present and non-empty in the API payload are emitted;
/// missing attributes (`性别`, `生日`, `身高`, `体重`, `血型`, `别名`) are
/// skipped rather than synthesized.
BangumiCharacterDetail parseBangumiCharacterDetail({
  required Map<String, dynamic> character,
  Object? persons,
  Object? subjects,
  AnimeCharacter? fallback,
  required String Function(String url) rewriteCover,
  required String Function(String url) rewriteAsset,
}) {
  final id = _int(character['id']) > 0
      ? _int(character['id'])
      : (fallback?.id ?? 0);
  final rawName = _text(character['name']);
  final name = rawName.isNotEmpty ? rawName : (fallback?.name ?? '');

  final images = _map(character['images']);
  final portrait = rewriteAsset(
    _firstText([images['large'], images['medium'], images['common'], images['grid']]),
  );
  final avatar = rewriteAsset(
    _firstText([
      images['medium'],
      images['grid'],
      images['small'],
      images['large'],
      fallback?.avatarUrl,
    ]),
  );

  String? localizedName;
  final aliases = <String>[];
  final infoboxValues = <String, String>{};
  final rawInfobox = character['infobox'];
  if (rawInfobox is List) {
    for (final entry in rawInfobox) {
      final map = _map(entry);
      final key = _text(map['key']);
      if (key.isEmpty) continue;
      final value = map['value'];
      if (key == '简体中文名' || key == '中文名') {
        final cn = _extractScalarValue(value);
        if (cn.isNotEmpty) localizedName ??= cn;
        continue;
      }
      if (key == '别名') {
        aliases.addAll(_extractAliasList(value));
        continue;
      }
      final scalar = _extractScalarValue(value);
      if (scalar.isNotEmpty) {
        infoboxValues.putIfAbsent(key, () => scalar);
      }
    }
  }

  final attributes = <BangumiCharacterAttribute>[];
  void addAttr(String label, String? val) {
    final clean = val?.trim() ?? '';
    if (clean.isEmpty) return;
    if (attributes.any((a) => a.label == label)) return;
    attributes.add(BangumiCharacterAttribute(label: label, value: clean));
  }

  final gender = _firstText([
    infoboxValues['性别'],
    _normalizeGender(_text(character['gender'])),
  ]);
  addAttr('性别', gender);

  final birthText = _formatBirthday(
    infoboxBirthday: infoboxValues['生日'],
    year: _int(character['birth_year']),
    month: _int(character['birth_mon']),
    day: _int(character['birth_day']),
  );
  addAttr('生日', birthText);
  addAttr('身高', infoboxValues['身高']);
  addAttr('体重', infoboxValues['体重']);
  addAttr(
    '血型',
    _firstText([
      infoboxValues['血型'],
      _formatBloodType(_int(character['blood_type'])),
    ]),
  );

  // Include any remaining factual attributes such as 三围, 年龄, 星座, 出身地
  // without copying raw source URLs into attribute chips.
  const extraPriority = ['年龄', '星座', '三围', '出身地', '声优'];
  for (final key in extraPriority) {
    addAttr(key, infoboxValues[key]);
  }

  final uniqueAliases = <String>[];
  final seenAliases = <String>{
    if (name.isNotEmpty) name,
    if (localizedName != null && localizedName.isNotEmpty) localizedName,
  };
  for (final alias in aliases) {
    if (seenAliases.add(alias)) uniqueAliases.add(alias);
  }

  final actors = _parsePersons(persons, rewriteAsset, fallback?.cvName);
  final appearances = _parseSubjects(subjects, rewriteCover);

  return BangumiCharacterDetail(
    id: id,
    name: name,
    localizedName: localizedName,
    role: fallback?.role,
    portraitUrl: portrait.isNotEmpty
        ? portrait
        : (avatar.isNotEmpty ? avatar : null),
    avatarUrl: avatar.isNotEmpty ? avatar : null,
    summary: sanitizeBangumiText(_text(character['summary'])),
    aliases: uniqueAliases,
    attributes: attributes,
    actors: actors,
    appearances: appearances,
    enriched: true,
  );
}

List<BangumiCharacterPerson> _parsePersons(
  Object? raw,
  String Function(String url) rewriteAsset,
  String? fallbackCv,
) {
  final list = _maps(raw);
  final result = <BangumiCharacterPerson>[];
  final seen = <String>{};
  for (final entry in list) {
    final name = _text(entry['name']);
    if (name.isEmpty) continue;
    final id = _int(entry['id']);
    final key = id > 0 ? 'id:$id' : 'name:$name';
    if (!seen.add(key)) continue;
    final images = _map(entry['images']);
    final avatar = rewriteAsset(
      _firstText([images['medium'], images['grid'], images['small'], images['large']]),
    );
    final subjectTitle = _firstText([entry['subject_name_cn'], entry['subject_name']]);
    result.add(
      BangumiCharacterPerson(
        id: id,
        name: name,
        avatarUrl: avatar.isEmpty ? null : avatar,
        subjectTitle: subjectTitle.isEmpty ? null : subjectTitle,
      ),
    );
  }
  if (result.isEmpty && fallbackCv != null && fallbackCv.trim().isNotEmpty) {
    for (final part in fallbackCv.split(RegExp(r'[/、,，]+'))) {
      final name = part.trim();
      if (name.isEmpty || !seen.add('name:$name')) continue;
      result.add(BangumiCharacterPerson(id: 0, name: name));
    }
  }
  return result;
}

List<BangumiCharacterSubject> _parseSubjects(
  Object? raw,
  String Function(String url) rewriteCover,
) {
  final result = <BangumiCharacterSubject>[];
  final seenIds = <int>{};
  for (final entry in _maps(raw)) {
    final id = _int(entry['id']);
    if (id <= 0 || !seenIds.add(id)) continue;
    final name = _text(entry['name']);
    final nameCn = _text(entry['name_cn']);
    final title = nameCn.isNotEmpty ? nameCn : name;
    if (title.isEmpty) continue;
    final images = _map(entry['images']);
    final cover = rewriteCover(
      _firstText([
        images['common'],
        images['medium'],
        images['large'],
        images['small'],
        images['grid'],
        entry['image'],
      ]),
    );
    final type = _int(entry['type']);
    final playable = type == 2;
    result.add(
      BangumiCharacterSubject(
        staffRole: _text(entry['staff']),
        playable: playable,
        item: AnimeItem(
          key: 'bangumi:$id',
          title: title,
          originalTitle: nameCn.isNotEmpty && name.isNotEmpty && name != nameCn
              ? name
              : null,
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

String _extractScalarValue(Object? value) {
  if (value is String) return value.trim();
  if (value is num) return value.toString();
  if (value is List) {
    final parts = <String>[];
    for (final item in value) {
      if (item is String && item.trim().isNotEmpty) {
        parts.add(item.trim());
      } else if (item is Map) {
        final v = _text(item['v']);
        if (v.isNotEmpty) parts.add(v);
      }
    }
    return parts.join(' / ');
  }
  return '';
}

List<String> _extractAliasList(Object? value) {
  if (value is String) {
    return value
        .split(RegExp(r'[/、,，\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  if (value is List) {
    final out = <String>[];
    for (final item in value) {
      if (item is String && item.trim().isNotEmpty) {
        out.add(item.trim());
      } else if (item is Map) {
        final v = _text(item['v']);
        if (v.isNotEmpty) out.add(v);
      }
    }
    return out;
  }
  return const [];
}

String _normalizeGender(String raw) => switch (raw.toLowerCase()) {
  'female' || 'f' || '女' => '女',
  'male' || 'm' || '男' => '男',
  _ => raw,
};

String _formatBirthday({
  String? infoboxBirthday,
  required int year,
  required int month,
  required int day,
}) {
  final info = infoboxBirthday?.trim() ?? '';
  if (info.isNotEmpty) return info;
  if (month > 0 && day > 0) {
    if (year > 0) return '$year-$month-$day';
    return '$month月$day日';
  }
  return '';
}

String _formatBloodType(int type) => switch (type) {
  1 => 'A 型',
  2 => 'B 型',
  3 => 'AB 型',
  4 => 'O 型',
  _ => '',
};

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

String _firstText(List<Object?> values) {
  for (final value in values) {
    final text = _text(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}
