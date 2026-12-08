import 'anime_item.dart';
import 'anime_subject_detail.dart';

class BangumiCharacterAttribute {
  const BangumiCharacterAttribute({required this.label, required this.value});

  final String label;
  final String value;
}

class BangumiCharacterPerson {
  const BangumiCharacterPerson({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.subjectTitle,
  });

  final int id;
  final String name;
  final String? avatarUrl;
  final String? subjectTitle;
}

class BangumiCharacterSubject {
  const BangumiCharacterSubject({
    required this.item,
    required this.staffRole,
    required this.playable,
  });

  final AnimeItem item;
  final String staffRole;
  final bool playable;
}

/// Unified character detail parsed from Bangumi `/v0/characters/{id}` and its
/// linked `/persons` + `/subjects` endpoints. Missing fields remain `null` or
/// empty; placeholder labels such as "未知" are never fabricated.
class BangumiCharacterDetail {
  const BangumiCharacterDetail({
    required this.id,
    required this.name,
    this.localizedName,
    this.role,
    this.portraitUrl,
    this.avatarUrl,
    this.summary = '',
    this.aliases = const [],
    this.attributes = const [],
    this.actors = const [],
    this.appearances = const [],
    this.enriched = false,
  });

  final int id;
  final String name;
  final String? localizedName;
  final String? role;
  final String? portraitUrl;
  final String? avatarUrl;
  final String summary;
  final List<String> aliases;
  final List<BangumiCharacterAttribute> attributes;
  final List<BangumiCharacterPerson> actors;
  final List<BangumiCharacterSubject> appearances;
  final bool enriched;

  String get displayName =>
      (localizedName != null && localizedName!.isNotEmpty)
      ? localizedName!
      : name;
}

/// Route payload for opening `CharacterDetailPage` from `AnimeDetailPage`.
/// Carries the immediately available [character] summary for zero-blank-frame
/// placeholder rendering while full Bangumi metadata loads asynchronously.
class CharacterDetailRequest {
  const CharacterDetailRequest({
    required this.character,
    this.subjectTitle,
  });

  final AnimeCharacter character;
  final String? subjectTitle;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CharacterDetailRequest &&
          character.id == other.character.id &&
          character.name == other.character.name &&
          character.role == other.character.role &&
          character.avatarUrl == other.character.avatarUrl &&
          character.cvName == other.character.cvName &&
          subjectTitle == other.subjectTitle;

  @override
  int get hashCode => Object.hash(
    character.id,
    character.name,
    character.role,
    character.avatarUrl,
    character.cvName,
    subjectTitle,
  );
}
