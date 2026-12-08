import 'video_summary.dart';

import '../core/content/content_text.dart';

class PagedItems<T> {
  const PagedItems({
    required this.items,
    required this.page,
    required this.hasMore,
  });

  final List<T> items;
  final int page;
  final bool hasMore;
}

enum SearchTab { all, video, bangumi, live, user }

extension SearchTabInfo on SearchTab {
  String get label => switch (this) {
    SearchTab.all => '综合',
    SearchTab.video => '视频',
    SearchTab.bangumi => '番剧影视',
    SearchTab.live => '直播',
    SearchTab.user => 'UP主',
  };
}

enum SearchOrder { general, views, newest, danmaku, favorites }

extension SearchOrderInfo on SearchOrder {
  String get label => switch (this) {
    SearchOrder.general => '综合排序',
    SearchOrder.views => '最多播放',
    SearchOrder.newest => '最新发布',
    SearchOrder.danmaku => '最多弹幕',
    SearchOrder.favorites => '最多收藏',
  };

  String get value => switch (this) {
    SearchOrder.general => '',
    SearchOrder.views => 'click',
    SearchOrder.newest => 'pubdate',
    SearchOrder.danmaku => 'dm',
    SearchOrder.favorites => 'stow',
  };
}

enum SearchDuration { all, under10, from10To30, from30To60, over60 }

extension SearchDurationInfo on SearchDuration {
  String get label => switch (this) {
    SearchDuration.all => '全部时长',
    SearchDuration.under10 => '10分钟以下',
    SearchDuration.from10To30 => '10-30分钟',
    SearchDuration.from30To60 => '30-60分钟',
    SearchDuration.over60 => '60分钟以上',
  };

  int get value => switch (this) {
    SearchDuration.all => 0,
    SearchDuration.under10 => 1,
    SearchDuration.from10To30 => 2,
    SearchDuration.from30To60 => 3,
    SearchDuration.over60 => 4,
  };
}

class SearchFilters {
  const SearchFilters({
    this.order = SearchOrder.general,
    this.duration = SearchDuration.all,
    this.tid = 0,
  });

  final SearchOrder order;
  final SearchDuration duration;
  final int tid;

  bool get hasExtra => duration != SearchDuration.all || tid > 0;

  SearchFilters copyWith({
    SearchOrder? order,
    SearchDuration? duration,
    int? tid,
  }) => SearchFilters(
    order: order ?? this.order,
    duration: duration ?? this.duration,
    tid: tid ?? this.tid,
  );
}

class SearchRequest {
  const SearchRequest({
    required this.keyword,
    required this.tab,
    this.filters = const SearchFilters(),
  });

  final String keyword;
  final SearchTab tab;
  final SearchFilters filters;

  SearchRequest copyWith({SearchTab? tab, SearchFilters? filters}) =>
      SearchRequest(
        keyword: keyword,
        tab: tab ?? this.tab,
        filters: filters ?? this.filters,
      );

  @override
  bool operator ==(Object other) =>
      other is SearchRequest &&
      other.keyword == keyword &&
      other.tab == tab &&
      other.filters.order == filters.order &&
      other.filters.duration == filters.duration &&
      other.filters.tid == filters.tid;

  @override
  int get hashCode =>
      Object.hash(keyword, tab, filters.order, filters.duration, filters.tid);
}

class SearchFocus {
  const SearchFocus({this.user, this.bangumi});

  final SearchUserItem? user;
  final BangumiSearchItem? bangumi;

  bool get isEmpty => user == null && bangumi == null;
}

class SearchPageData {
  const SearchPageData({
    required this.tab,
    required this.page,
    required this.hasMore,
    this.videos = const [],
    this.users = const [],
    this.bangumi = const [],
    this.films = const [],
    this.live = const [],
    this.focus,
  });

  final SearchTab tab;
  final int page;
  final bool hasMore;
  final List<VideoSummary> videos;
  final List<SearchUserItem> users;
  final List<BangumiSearchItem> bangumi;

  /// `media_ft` results only. [bangumi] also contains them for the legacy
  /// combined list; the unified search uses this split for its 影视 tab.
  final List<BangumiSearchItem> films;
  final List<LiveSearchItem> live;
  final SearchFocus? focus;
}

class SearchUserVideo {
  const SearchUserVideo({
    required this.bvid,
    required this.title,
    required this.coverUrl,
    this.duration = '',
  });

  final String bvid;
  final String title;
  final String coverUrl;
  final String duration;

  factory SearchUserVideo.fromJson(Map<String, dynamic> json) =>
      SearchUserVideo(
        bvid: json['bvid']?.toString() ?? '',
        title: stripHtml(json['title']?.toString() ?? ''),
        coverUrl: normalizeMediaUrl(
          (json['pic'] ?? json['cover'])?.toString() ?? '',
        ),
        duration: json['duration']?.toString() ?? '',
      );
}

class SearchUserItem {
  const SearchUserItem({
    required this.mid,
    required this.name,
    required this.faceUrl,
    required this.level,
    required this.fans,
    required this.videoCount,
    required this.sign,
    this.nameHtml = '',
    this.isSeniorMember = false,
    this.verifyType = -1,
    this.recentVideos = const [],
  });

  final int mid;
  final String name;
  final String nameHtml;
  final String faceUrl;
  final int level;
  final int fans;
  final int videoCount;
  final String sign;
  final bool isSeniorMember;

  /// Bilibili official verification: -1 none, 0 personal, 1 organization.
  final int verifyType;
  final List<SearchUserVideo> recentVideos;

  factory SearchUserItem.fromJson(Map<String, dynamic> json) {
    final senior = asInt(json['is_senior_member']) == 1;
    final rawVideos = json['res'];
    final verify = json['official_verify'];
    final rawVerify = verify is Map
        ? asInt(verify['type'], fallback: -1)
        : asInt(json['verify_type'], fallback: -1);
    // Bilibili reports 127 for "not verified".
    final verifyType = rawVerify == 127 ? -1 : rawVerify;
    final rawName = (json['uname'] ?? json['name'])?.toString() ?? '';
    return SearchUserItem(
      mid: asInt(json['mid'] ?? json['uid']),
      name: stripHtml(rawName),
      nameHtml: rawName,
      faceUrl: normalizeMediaUrl(
        (json['upic'] ?? json['face'])?.toString() ?? '',
      ),
      level: asInt(json['level']),
      fans: asInt(json['fans']),
      videoCount: asInt(json['videos']),
      sign: json['usign']?.toString() ?? '',
      isSeniorMember: senior,
      verifyType: verifyType,
      recentVideos: rawVideos is List
          ? [
              for (final entry in rawVideos)
                if (entry is Map<String, dynamic>)
                  SearchUserVideo.fromJson(entry),
            ]
          : const [],
    );
  }
}

class BangumiEpisodeItem {
  const BangumiEpisodeItem({
    required this.id,
    required this.title,
    required this.url,
    this.coverUrl = '',
  });

  final int id;
  final String title;
  final String url;
  final String coverUrl;

  factory BangumiEpisodeItem.fromJson(Map<String, dynamic> json) =>
      BangumiEpisodeItem(
        id: asInt(json['id']),
        title: stripHtml(json['title']?.toString() ?? ''),
        url: json['url']?.toString() ?? '',
        coverUrl: normalizeMediaUrl(json['cover']?.toString() ?? ''),
      );
}

List<String> _tags(Object? value) {
  if (value is List) return value.whereType<String>().toList();
  if (value is String && value.trim().isNotEmpty) {
    return [
      for (final part in value.split(RegExp(r'[/、,]')))
        if (part.trim().isNotEmpty) part.trim(),
    ];
  }
  return const [];
}

class BangumiSearchItem {
  const BangumiSearchItem({
    required this.seasonId,
    required this.title,
    required this.coverUrl,
    required this.subtitle,
    this.score,
    this.titleHtml = '',
    this.mediaId = 0,
    this.seasonTypeName = '',
    this.areas = '',
    this.styles = '',
    this.desc = '',
    this.pubtime = 0,
    this.url = '',
    this.episodes = const [],
  });

  final int seasonId;
  final String title;
  final String coverUrl;
  final String subtitle;
  final double? score;
  final String titleHtml;
  final int mediaId;
  final String seasonTypeName;
  final String areas;
  final String styles;
  final String desc;
  final int pubtime;

  /// Search result URL. Some `media_ft` films report no season id but still
  /// carry a playable `ss…` / `ep…` URL.
  final String url;
  final List<BangumiEpisodeItem> episodes;

  /// Whether the item can be resolved by the PGC season endpoint. A null or
  /// empty `eps` list must never discard a film that has a season or play URL.
  bool get hasPlayableTarget =>
      seasonId > 0 ||
      RegExp(r'(?:ss|ep)\d+', caseSensitive: false).hasMatch(url);

  factory BangumiSearchItem.fromJson(Map<String, dynamic> json) {
    final mediaScore = json['media_score'];
    final areas = _tags(json['areas']);
    final styles = _tags(json['styles']);
    final tags = [...areas, ...styles];
    final rawTitle = json['title']?.toString() ?? '';
    final rawEps = json['eps'];
    return BangumiSearchItem(
      seasonId: asInt(json['season_id']),
      title: stripHtml(rawTitle),
      titleHtml: rawTitle,
      coverUrl: normalizeMediaUrl(json['cover']?.toString() ?? ''),
      subtitle: [
        if (json['index_show'] is String &&
            (json['index_show'] as String).isNotEmpty)
          json['index_show'] as String,
        if (tags.isNotEmpty) tags.take(2).join(' · '),
      ].join(' · '),
      score: mediaScore is Map
          ? asDouble(mediaScore['score'])
          : asDouble(json['score']),
      mediaId: asInt(json['media_id'] ?? json['pgc_season_id']),
      seasonTypeName: json['season_type_name']?.toString() ?? '',
      areas: areas.join('/'),
      styles: styles.join('/'),
      desc: stripHtml(json['desc']?.toString() ?? ''),
      pubtime: asInt(json['pubtime']),
      url: json['url']?.toString() ?? '',
      episodes: rawEps is List
          ? [
              for (final entry in rawEps)
                if (entry is Map<String, dynamic>)
                  BangumiEpisodeItem.fromJson(entry),
            ]
          : const [],
    );
  }
}

class LiveSearchItem {
  const LiveSearchItem({
    required this.roomId,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    required this.online,
    required this.areaName,
    this.ownerFace = '',
    this.titleHtml = '',
  });

  final int roomId;
  final String title;
  final String coverUrl;
  final String ownerName;
  final int online;
  final String areaName;
  final String ownerFace;
  final String titleHtml;

  factory LiveSearchItem.fromJson(Map<String, dynamic> json) {
    final rawTitle = json['title']?.toString() ?? '';
    final watched = json['watched_show'];
    return LiveSearchItem(
      roomId: asInt(json['roomid']),
      title: stripHtml(rawTitle),
      titleHtml: rawTitle,
      coverUrl: normalizeMediaUrl(
        (json['cover'] ?? json['user_cover'])?.toString() ?? '',
      ),
      ownerName: json['uname']?.toString() ?? '',
      online: asInt(
        json['online'] ?? (watched is Map ? watched['num'] : watched),
      ),
      areaName:
          (json['area_name'] ?? json['cate_name'])?.toString().trim() ?? '',
      ownerFace: normalizeMediaUrl(
        (json['uface'] ?? json['face'])?.toString() ?? '',
      ),
    );
  }
}

class SearchSuggestion {
  const SearchSuggestion({required this.term, required this.label});

  final String term;
  final String label;

  factory SearchSuggestion.fromJson(Map<String, dynamic> json) =>
      SearchSuggestion(
        term: (json['value'] ?? json['term'] ?? json['name'] ?? '').toString(),
        label: (json['name'] ?? json['value'] ?? json['term'] ?? '').toString(),
      );
}

class SearchHotWord {
  const SearchHotWord({
    required this.keyword,
    required this.showName,
    required this.heatScore,
    this.isHot = false,
    this.isNew = false,
  });

  final String keyword;
  final String showName;
  final int heatScore;
  final bool isHot;
  final bool isNew;

  factory SearchHotWord.fromTrending(Map<String, dynamic> json) =>
      SearchHotWord(
        keyword: json['keyword']?.toString() ?? '',
        showName: json['show_name']?.toString() ?? '',
        heatScore: asInt(json['heat_score']),
        isHot: json['icon']?.toString().isNotEmpty == true,
      );

  factory SearchHotWord.fromHotword(Map<String, dynamic> json) => SearchHotWord(
    keyword: json['keyword']?.toString() ?? '',
    showName: json['show_name']?.toString() ?? '',
    heatScore: (asDouble(json['heat_score'] ?? json['score']) ?? 0).round(),
    isHot: json['icon']?.toString().isNotEmpty == true,
    isNew: asInt(json['word_type']) == 8,
  );
}
