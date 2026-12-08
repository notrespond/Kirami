import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/widgets/pili_toast.dart';
import '../../../../features/anime/models/anime_item.dart';
import '../../../../features/anime/models/anime_stream_models.dart';
import '../../../../features/anime/models/anime_subject_detail.dart';
import '../../../../features/anime/models/anime_watch_progress.dart';
import '../../../../features/anime/pgc_navigation.dart';
import '../../../../features/anime/state/anime_providers.dart';
import '../../../../models/live_room.dart';
import '../../../../models/player_route_preview.dart';
import '../../../../models/search_items.dart';
import '../../../../models/video_summary.dart';

String followKeyForAnimeItem(AnimeItem item) => 'catalog:${item.key}';

bool isAnimeFollowed(List<AnimeWatchProgress> records, AnimeItem item) =>
    records.any(
      (record) => record.key == followKeyForAnimeItem(item) && record.followed,
    );

void toggleAnimeFollow(BuildContext context, WidgetRef ref, AnimeItem item) {
  final controller = ref.read(animeProgressProvider.notifier);
  final records = ref.read(animeProgressProvider).asData?.value ?? const [];
  final key = followKeyForAnimeItem(item);
  final existing = records
      .where((record) => record.key == key && record.followed)
      .firstOrNull;
  if (existing != null) {
    controller.remove(key);
    PiliToast.show(
      context,
      '已取消追番',
      kind: PiliToastKind.success,
      action: PiliToastAction(
        label: '撤销',
        onPressed: () => controller.recordProgress(existing),
      ),
    );
    return;
  }
  controller.recordProgress(
    AnimeWatchProgress(
      key: key,
      kind: 'catalog',
      title: item.title,
      coverUrl: item.coverUrl,
      seasonId: item.seasonId,
      ruleId: item.ruleId ?? '',
      ruleName: item.ruleName ?? '',
      detailUrl: item.detailUrl ?? '',
      followed: true,
      updatedAt: DateTime.now(),
    ),
  );
  PiliToast.show(
    context,
    '已追番「${item.title}」',
    kind: PiliToastKind.success,
    action: PiliToastAction(
      label: '撤销',
      onPressed: () => controller.remove(key),
    ),
  );
}

AnimeItem animeItemFromPgc(BangumiSearchItem item) {
  final target = parsePgcTarget(item.url);
  final seasonId = item.seasonId > 0 ? item.seasonId : (target?.seasonId ?? 0);
  return AnimeItem(
    key: seasonId > 0 ? 'pgc:$seasonId' : 'pgc-url:${item.url}',
    title: item.title,
    coverUrl: item.coverUrl,
    score: item.score,
    badge: item.subtitle,
    detailUrl: item.url,
    seasonId: seasonId,
    source: AnimeCatalogSource.pgc,
  );
}

void openPgcSearchItem(BuildContext context, BangumiSearchItem item) {
  if (item.url.isNotEmpty &&
      openPgcFromUrl(
        context,
        item.url,
        title: item.title,
        coverUrl: item.coverUrl,
      )) {
    return;
  }
  if (item.seasonId > 0) {
    final epId = item.episodes.isEmpty ? 0 : item.episodes.first.id;
    openPgcPlayer(
      context,
      seasonId: item.seasonId,
      epId: epId,
      title: item.title,
      coverUrl: item.coverUrl,
    );
    return;
  }
  if (item.url.isNotEmpty) {
    context.push(
      Uri(path: '/bangumi', queryParameters: {'url': item.url}).toString(),
    );
  }
}

void openAnimeLibraryItem(BuildContext context, AnimeItem item) {
  if (item.isPgc) {
    openPgcPlayer(
      context,
      seasonId: item.seasonId,
      title: item.title,
      coverUrl: item.coverUrl,
    );
    return;
  }
  context.push('/anime/detail', extra: AnimeDetailRequest(item: item));
}

void openVodHit(
  BuildContext context,
  AnimeSearchHit hit, {
  int seasonId = 0,
  String title = '',
  String coverUrl = '',
  List<AnimeSearchHit> alternateHits = const [],
}) {
  context.push(
    '/anime/player',
    extra: AnimePlaybackRequest(
      hit: hit,
      seasonId: seasonId,
      title: title.isEmpty ? hit.title : title,
      coverUrl: coverUrl.isEmpty ? hit.coverUrl : coverUrl,
      progressKey: animeProgressKey(
        seasonId: seasonId,
        ruleId: hit.sourceId,
        detailUrl: hit.detailUrl,
      ),
      alternateHits: alternateHits,
    ),
  );
}

void openSearchVideo(BuildContext context, VideoSummary video) {
  if (video.bvid.isEmpty && video.aid <= 0) return;
  context.push(
    video.bvid.isNotEmpty
        ? '/player?bvid=${video.bvid}${video.cid > 0 ? '&cid=${video.cid}' : ''}'
        : '/player?bvid=${video.bvid}',
    extra: PlayerRoutePreview.fromSummary(video),
  );
}

void openSearchUser(BuildContext context, SearchUserItem user) {
  context.push('/profile?mid=${user.mid}');
}

LiveRoom liveRoomFromSearch(LiveSearchItem item) => LiveRoom(
  roomId: item.roomId,
  uid: 0,
  title: item.title,
  coverUrl: item.coverUrl,
  ownerName: item.ownerName,
  ownerFace: item.ownerFace,
  areaName: item.areaName,
  areaId: 0,
  parentAreaId: 0,
  online: item.online,
  live: true,
);

void openSearchLive(BuildContext context, LiveSearchItem item) {
  context.push('/live/${item.roomId}', extra: liveRoomFromSearch(item));
}
