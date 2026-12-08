import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../../models/update_manifest.dart';
import '../constants/api_constants.dart';
import '../constants/update_constants.dart';

abstract interface class ChangelogRepository {
  Future<List<UpdateRelease>> loadLocal();

  Future<List<UpdateRelease>> fetchRemote({CancelToken? cancelToken});
}

class BiliChangelogRepository implements ChangelogRepository {
  BiliChangelogRepository({
    Dio? dio,
    AssetBundle? bundle,
    this.localAsset = 'assets/changelog.json',
    this.primaryUrl = UpdateConstants.changelogUrl,
    this.fallbackUrl = UpdateConstants.changelogFallbackUrl,
  }) : dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 8),
               receiveTimeout: const Duration(seconds: 12),
               headers: ApiConstants.headers,
             ),
           ),
       bundle = bundle ?? rootBundle;

  final Dio dio;
  final AssetBundle bundle;
  final String localAsset;
  final String primaryUrl;
  final String fallbackUrl;

  @override
  Future<List<UpdateRelease>> loadLocal() async {
    try {
      final raw = await bundle.loadString(localAsset);
      return parseUpdateReleases(jsonDecode(raw));
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<UpdateRelease>> fetchRemote({CancelToken? cancelToken}) async {
    for (final url in [primaryUrl, fallbackUrl]) {
      if (!isValidUpdateUrl(url)) continue;
      try {
        final response = await dio.get<List<int>>(
          url,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.bytes),
        );
        final bytes = response.data;
        if (bytes == null || bytes.isEmpty) continue;
        final decoded = jsonDecode(utf8.decode(bytes));
        final releases = parseUpdateReleases(decoded);
        if (releases.isNotEmpty) return releases;
      } catch (_) {
        // Try the next mirror; the bundled asset remains the offline fallback.
      }
    }
    return const [];
  }
}

/// Merges changelog sources by version. A newer build or a richer entry wins.
List<UpdateRelease> mergeChangelog(List<List<UpdateRelease>> groups) {
  final byVersion = <String, UpdateRelease>{};
  for (final group in groups) {
    for (final release in group) {
      if (release.version.isEmpty) continue;
      final existing = byVersion[release.version];
      if (existing == null ||
          release.buildNumber > existing.buildNumber ||
          (release.buildNumber == existing.buildNumber &&
              _contentScore(release) > _contentScore(existing))) {
        byVersion[release.version] = release;
      }
    }
  }
  final releases = byVersion.values.toList()
    ..sort((a, b) {
      final compared = compareVersions(b.version, a.version);
      if (compared != 0) return compared;
      return b.buildNumber.compareTo(a.buildNumber);
    });
  return releases;
}

int _contentScore(UpdateRelease release) =>
    (release.highlights.isNotEmpty ? 2 : 0) +
    release.sections.values.fold<int>(0, (sum, items) => sum + items.length) +
    (release.releaseNotesUrl.isNotEmpty ? 1 : 0) +
    release.notes.length;
