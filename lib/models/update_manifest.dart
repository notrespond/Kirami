class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.date,
    required this.notes,
    required this.downloadUrl,
    required this.sha256,
    this.channel = 'stable',
    this.buildNumber = 0,
    this.fallbackUrl = '',
    this.mandatory = false,
    this.fileSize = 0,
    this.highlights = '',
    this.sections = const {},
    this.releaseNotesUrl = '',
  });

  final String version;
  final String date;
  final List<String> notes;
  final String downloadUrl;
  final String sha256;
  final String channel;

  /// Monotonic build number from `pubspec.yaml` (`x.y.z+build`).
  final int buildNumber;

  /// Optional second HTTPS mirror for the same installer.
  final String fallbackUrl;

  final bool mandatory;

  /// Exact installer size in bytes; `0` means "not provided".
  final int fileSize;

  /// One-line summary shown in the changelog and post-update prompt.
  final String highlights;

  /// Structured notes: `added`, `improved`, `fixed`.
  final Map<String, List<String>> sections;

  /// GitHub/Gitee release page for the version.
  final String releaseNotesUrl;

  List<String> get addedNotes => sections['added'] ?? const [];

  List<String> get improvedNotes => sections['improved'] ?? const [];

  List<String> get fixedNotes => sections['fixed'] ?? const [];

  bool get hasSections =>
      addedNotes.isNotEmpty || improvedNotes.isNotEmpty || fixedNotes.isNotEmpty;

  /// Flattened notes for legacy rendering and clipboard output.
  List<String> get allNotes => [
    if (notes.isNotEmpty) ...notes,
    if (notes.isEmpty) ...[
      ...addedNotes,
      ...improvedNotes,
      ...fixedNotes,
    ],
  ];

  UpdateRelease copyWith({String? version, String? channel}) => UpdateRelease(
    version: version ?? this.version,
    date: date,
    notes: notes,
    downloadUrl: downloadUrl,
    sha256: sha256,
    channel: channel ?? this.channel,
    buildNumber: buildNumber,
    fallbackUrl: fallbackUrl,
    mandatory: mandatory,
    fileSize: fileSize,
    highlights: highlights,
    sections: sections,
    releaseNotesUrl: releaseNotesUrl,
  );

  factory UpdateRelease.fromJson(Map<String, dynamic> json) {
    final rawNotes = json['notes'] ?? json['changelog'];
    final notes = <String>[];
    if (rawNotes is List) {
      for (final line in rawNotes) {
        final value = line?.toString().trim() ?? '';
        if (value.isNotEmpty) notes.add(value);
      }
    } else if (rawNotes is String && rawNotes.trim().isNotEmpty) {
      notes.addAll(
        rawNotes
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty),
      );
    }
    final sections = <String, List<String>>{};
    final rawSections = json['sections'];
    if (rawSections is Map) {
      for (final entry in rawSections.entries) {
        final key = entry.key?.toString() ?? '';
        final list = entry.value;
        if (list is! List) continue;
        final values = <String>[
          for (final item in list)
            if (item?.toString().trim().isNotEmpty ?? false)
              item.toString().trim(),
        ];
        if (values.isNotEmpty) sections[key] = values;
      }
    }
    final highlights = json['highlights']?.toString().trim() ?? '';
    final legacyNotes = notes.isNotEmpty
        ? notes
        : [
            if (highlights.isNotEmpty) highlights,
            for (final values in sections.values) ...values,
          ];
    return UpdateRelease(
      version: json['version']?.toString() ?? '',
      date:
          json['date']?.toString() ??
          json['releaseDate']?.toString() ??
          '',
      notes: legacyNotes,
      downloadUrl: json['downloadUrl']?.toString() ?? '',
      sha256: json['sha256']?.toString() ?? '',
      channel: json['channel']?.toString() ?? 'stable',
      buildNumber: _asInt(json['buildNumber']),
      fallbackUrl: json['fallbackUrl']?.toString() ?? '',
      mandatory: json['mandatory'] == true,
      fileSize: _asInt(json['fileSize']),
      highlights: highlights,
      sections: sections,
      releaseNotesUrl: json['releaseNotesUrl']?.toString() ?? '',
    );
  }
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

class UpdateManifest {
  const UpdateManifest({required this.latest, required this.releases});

  final UpdateRelease latest;
  final List<UpdateRelease> releases;

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    // New flat `latest.json`: the top-level object is the release itself.
    if (json['version'] != null) {
      final release = UpdateRelease.fromJson(json);
      return UpdateManifest(latest: release, releases: [release]);
    }
    // Legacy channel manifest: { latest: {...}, releases: [...] }.
    final rawReleases = json['releases'];
    final releases = <UpdateRelease>[];
    if (rawReleases is List) {
      for (final entry in rawReleases) {
        if (entry is! Map) continue;
        releases.add(UpdateRelease.fromJson(Map<String, dynamic>.from(entry)));
      }
    }
    final latestJson = json['latest'];
    final latest = latestJson is Map
        ? UpdateRelease.fromJson(Map<String, dynamic>.from(latestJson))
        : releases.isEmpty
        ? const UpdateRelease(
            version: '',
            date: '',
            notes: [],
            downloadUrl: '',
            sha256: '',
          )
        : releases.first;
    return UpdateManifest(latest: latest, releases: releases);
  }
}

/// Parses a changelog payload: a bare list, `{releases: [...]}` or one flat
/// release object. Returns an empty list for malformed input instead of
/// throwing, so an old/broken remote changelog never blanks the dialog.
List<UpdateRelease> parseUpdateReleases(Object? decoded) {
  Object? raw = decoded;
  if (decoded is Map) {
    raw = decoded['releases'] ?? (decoded['version'] != null ? [decoded] : null);
  }
  if (raw is! List) return const [];
  final releases = <UpdateRelease>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final release = UpdateRelease.fromJson(Map<String, dynamic>.from(entry));
    if (release.version.isNotEmpty) releases.add(release);
  }
  return releases;
}

List<int> _versionParts(String value) {
  final core = value.trim().split(RegExp(r'[-+]')).first;
  return [
    for (final part in core.split('.'))
      int.tryParse(part.replaceAll(RegExp(r'[^0-9].*'), '')) ?? 0,
  ];
}

/// Compares the numeric `major.minor.patch[.build]` portions.
int compareVersions(String candidate, String current) {
  final a = _versionParts(candidate);
  final b = _versionParts(current);
  final length = a.length > b.length ? a.length : b.length;
  for (var index = 0; index < length; index++) {
    final left = index < a.length ? a[index] : 0;
    final right = index < b.length ? b[index] : 0;
    if (left != right) return left > right ? 1 : -1;
  }
  return 0;
}

bool isNewerVersion(String candidate, String current) =>
    compareVersions(candidate, current) > 0;

/// SemVer first, then the pubspec build number when the versions are equal.
bool isNewerRelease(
  UpdateRelease release, {
  required String currentVersion,
  required int currentBuildNumber,
}) {
  final compared = compareVersions(release.version, currentVersion);
  if (compared != 0) return compared > 0;
  return release.buildNumber > currentBuildNumber;
}

bool isValidUpdateUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}
