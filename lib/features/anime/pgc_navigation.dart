import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'models/anime_item.dart';
import 'models/anime_stream_models.dart';

/// Parsed `ss`/`ep` target from a Bilibili URL, a bare id, or a text blob.
class PgcRouteTarget {
  const PgcRouteTarget({this.seasonId = 0, this.epId = 0});

  final int seasonId;
  final int epId;

  bool get isValid => seasonId > 0 || epId > 0;
}

final _ssPattern = RegExp(r'(?<![0-9A-Za-z])ss(\d+)', caseSensitive: false);
final _epPattern = RegExp(r'(?<![0-9A-Za-z])ep(\d+)', caseSensitive: false);

PgcRouteTarget? parsePgcTarget(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final ss = _ssPattern.firstMatch(text);
  final ep = _epPattern.firstMatch(text);
  final seasonId = int.tryParse(ss?.group(1) ?? '') ?? 0;
  final epId = int.tryParse(ep?.group(1) ?? '') ?? 0;
  if (seasonId <= 0 && epId <= 0) return null;
  return PgcRouteTarget(seasonId: seasonId, epId: epId);
}

void openPgcPlayer(
  BuildContext context, {
  required int seasonId,
  int epId = 0,
  String title = '',
  String coverUrl = '',
  int startPositionMs = 0,
}) {
  if (seasonId <= 0) return;
  context.push(
    '/anime/player',
    extra: AnimePlaybackRequest.pgc(
      seasonId: seasonId,
      epId: epId,
      title: title,
      coverUrl: coverUrl,
      startPositionMs: startPositionMs,
    ),
  );
}

/// Returns true when [url] is a PGC `ss`/`ep` link and was routed to the
/// unified player.
bool openPgcFromUrl(
  BuildContext context,
  String url, {
  String title = '',
  String coverUrl = '',
}) {
  final target = parsePgcTarget(url);
  if (target == null) return false;
  if (target.seasonId > 0) {
    openPgcPlayer(
      context,
      seasonId: target.seasonId,
      epId: target.epId,
      title: title,
      coverUrl: coverUrl,
    );
    return true;
  }
  // `ep` links do not carry the season id in the URL; the player resolves it
  // from `/pgc/view/web/season` once a season id is known. The public season
  // endpoint accepts `ep_id`, so let the player resolve an ep-only request.
  context.push(
    '/anime/player',
    extra: AnimePlaybackRequest(
      hit: AnimeSearchHit(
        sourceId: 'bili_pgc',
        sourceName: 'B站官源',
        title: title,
        detailUrl: url,
        coverUrl: coverUrl,
      ),
      pgc: PgcPlaybackRef(
        seasonId: 0,
        epId: target.epId,
        title: title,
        coverUrl: coverUrl,
      ),
      title: title,
      coverUrl: coverUrl,
      progressKey: 'pgc:ep:${target.epId}',
    ),
  );
  return true;
}
