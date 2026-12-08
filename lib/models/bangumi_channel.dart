import '../core/content/content_text.dart';
import 'home_channel.dart';

class BangumiPosterItem {
  const BangumiPosterItem({
    required this.seasonId,
    required this.seasonType,
    required this.title,
    required this.coverUrl,
    required this.episodesText,
    required this.url,
    this.badge = '',
    this.score,
    this.playCount,
  });

  final int seasonId;
  final int seasonType;
  final String title;
  final String coverUrl;
  final String episodesText;
  final String url;
  final String badge;
  final double? score;
  final int? playCount;

  String get categoryLabel => seasonType == 4 ? '国创' : '番剧';

  String get thumbCoverUrl => bangumiThumbnail(coverUrl, width: 480);

  String get scoreText => score == null ? '' : score!.toStringAsFixed(1);

  String get playText => playCount == null ? '' : formatCount(playCount!);

  factory BangumiPosterItem.fromSeason(Map<String, dynamic> json) {
    final link = json['link']?.toString() ?? '';
    final seasonId = asInt(json['season_id']);
    return BangumiPosterItem(
      seasonId: seasonId,
      seasonType: asInt(json['season_type'], fallback: 1),
      title: stripHtml(json['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(json['cover']?.toString() ?? ''),
      episodesText: json['index_show']?.toString() ?? '',
      url: link.isNotEmpty
          ? link
          : 'https://www.bilibili.com/bangumi/play/ss$seasonId',
      badge: json['badge']?.toString() ?? '',
      score: asDouble(json['score']),
      playCount: _numericCount(json['play'] ?? json['order']),
    );
  }

  factory BangumiPosterItem.fromTimeline(
    Map<String, dynamic> episode, {
    required int seasonType,
  }) {
    final seasonId = asInt(episode['season_id']);
    return BangumiPosterItem(
      seasonId: seasonId,
      seasonType: seasonType,
      title: stripHtml(episode['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(episode['cover']?.toString() ?? ''),
      episodesText: episode['pub_index']?.toString() ?? '',
      url: 'https://www.bilibili.com/bangumi/play/ss$seasonId',
      playCount: _numericCount(episode['plays']),
    );
  }
}

class FollowedBangumi {
  const FollowedBangumi({
    required this.seasonId,
    required this.seasonType,
    required this.title,
    required this.coverUrl,
    required this.url,
    required this.progressText,
    required this.totalEpisodes,
    this.seasonTypeName = '',
    this.rawProgress = '',
    this.updateText = '',
    this.followStatus = 0,
    this.latestEpId = 0,
    this.isFinished = false,
    this.badge = '',
    this.subtitle = '',
  });

  final int seasonId;
  final int seasonType;
  final String title;
  final String coverUrl;
  final String url;
  final String progressText;
  final int totalEpisodes;
  final String seasonTypeName;

  /// Optional subtitle / alias returned by some follow-list variants. Search
  /// matches it alongside [title]; it is not painted on the poster card.
  final String subtitle;

  /// Raw `progress` string from the follow-list API, e.g. `看到第23话 0:11`.
  final String rawProgress;

  /// Episode progress shown on the poster, e.g. `全25话` / `更新至第8话`.
  final String updateText;

  /// 1 = 想看, 2 = 在看, 3 = 看过.
  final int followStatus;
  final int latestEpId;
  final bool isFinished;
  final String badge;

  String get categoryLabel => seasonType == 4 ? '国创' : '番剧';

  String get statusLabel => switch (followStatus) {
    1 => '想看',
    2 => '在看',
    3 => '看过',
    _ => '',
  };

  String get watchText => rawProgress.isNotEmpty ? rawProgress : '尚未观看';

  String get thumbCoverUrl => bangumiThumbnail(coverUrl, width: 192);

  FollowedBangumi copyWith({int? followStatus}) => FollowedBangumi(
    seasonId: seasonId,
    seasonType: seasonType,
    title: title,
    coverUrl: coverUrl,
    url: url,
    progressText: progressText,
    totalEpisodes: totalEpisodes,
    seasonTypeName: seasonTypeName,
    rawProgress: rawProgress,
    updateText: updateText,
    followStatus: followStatus ?? this.followStatus,
    latestEpId: latestEpId,
    isFinished: isFinished,
    badge: badge,
    subtitle: subtitle,
  );

  factory FollowedBangumi.fromJson(Map<String, dynamic> json) {
    final seasonId = asInt(json['season_id']);
    final seasonType = asInt(json['season_type'], fallback: 1);
    final total = asInt(
      json['formal_ep_count'],
      fallback: asInt(json['total_count']),
    );
    final progress = json['progress']?.toString().trim() ?? '';
    final newEpisode = json['new_ep'];
    final newEpisodeMap = newEpisode is Map
        ? Map<String, dynamic>.from(newEpisode)
        : const <String, dynamic>{};
    final isFinished = asInt(json['is_finish']) == 1;
    final newEpisodeShow = newEpisodeMap['index_show']?.toString() ?? '';
    final badge = json['badge']?.toString() ?? '';
    // The followed-list API returns a complete sentence such as
    // "看到第39话" or "看到正式PV 0:01". Only bare numeric values from older
    // fixtures need the fallback wording; never wrap an already-complete text.
    final progressText = progress.isNotEmpty
        ? (RegExp(r'^\d+$').hasMatch(progress)
              ? '看到第$progress话 / 全$total话'
              : progress)
        : total > 0
        ? '全$total话'
        : newEpisodeShow;
    final updateText = newEpisodeShow.isNotEmpty
        ? newEpisodeShow
        : total > 0
        ? (isFinished ? '全$total话' : '共$total话')
        : badge;
    return FollowedBangumi(
      seasonId: seasonId,
      seasonType: seasonType,
      title: stripHtml(json['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(json['cover']?.toString() ?? ''),
      url:
          json['url']?.toString() ??
          'https://www.bilibili.com/bangumi/play/ss$seasonId',
      progressText: progressText,
      totalEpisodes: total,
      seasonTypeName: json['season_type_name']?.toString() ?? '',
      rawProgress: progress,
      updateText: updateText,
      followStatus: asInt(json['follow_status']),
      latestEpId: asInt(newEpisodeMap['id']),
      isFinished: isFinished,
      badge: badge,
      subtitle: stripHtml(
        (json['subtitle'] ?? json['alias'] ?? json['title_alias'] ?? '')
            .toString(),
      ),
    );
  }
}

class BangumiTimelineDay {
  const BangumiTimelineDay({
    required this.dayOfWeek,
    required this.label,
    required this.items,
  });

  final int dayOfWeek;
  final String label;
  final List<BangumiPosterItem> items;
}

class BangumiShelfData {
  const BangumiShelfData({
    required this.items,
    required this.page,
    required this.hasMore,
    this.days = const [],
  });

  final List<BangumiPosterItem> items;
  final int page;
  final bool hasMore;
  final List<BangumiTimelineDay> days;
}

String bangumiThumbnail(String url, {required int width}) {
  final normalized = normalizeMediaUrl(url);
  final uri = Uri.tryParse(normalized);
  if (uri == null || normalized.contains('@')) return normalized;
  if (!uri.host.endsWith('.hdslb.com')) return normalized;
  final height = (width * 4 / 3).round();
  return '$normalized@${width}w_${height}h.webp';
}

int? _numericCount(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  final text = value.toString().trim();
  if (text.isEmpty || text == '-') return null;
  return int.tryParse(text);
}

extension BangumiFilterQuery on BangumiFilter {
  List<int> get seasonTypes => switch (this) {
    BangumiFilter.all => const [1, 4],
    BangumiFilter.bangumi => const [1],
    BangumiFilter.guochuang => const [4],
  };
}
