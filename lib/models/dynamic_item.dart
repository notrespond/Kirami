import 'dart:convert';

import '../core/content/content_text.dart';
import 'comment_item.dart';

class DynamicAuthor {
  const DynamicAuthor({required this.name, required this.face, this.mid = 0});

  final String name;
  final String face;
  final int mid;

  factory DynamicAuthor.fromJson(Map<String, dynamic> json) => DynamicAuthor(
    name: stripHtml(json['name']?.toString() ?? ''),
    face: normalizeMediaUrl(json['face']?.toString() ?? ''),
    mid: asInt(json['mid'] ?? json['uid']),
  );
}

class DynamicItem {
  const DynamicItem({
    required this.id,
    required this.type,
    required this.author,
    required this.timeText,
    required this.text,
    required this.title,
    required this.coverUrl,
    required this.bvid,
    required this.roomId,
    required this.areaName,
    required this.images,
    required this.originalText,
    required this.stats,
    this.seasonId = 0,
    this.epId = 0,
    this.commentType = 17,
    this.commentOid = '',
    this.forwardCount = 0,
    this.commentCount = 0,
    this.likeCount = 0,
    this.liked = false,
    this.original,
    this.biliJumpUrls = const [],
  });

  final String id;
  final String type;
  final DynamicAuthor author;
  final String timeText;
  final String text;
  final String title;
  final String coverUrl;
  final String bvid;
  final int roomId;
  final String areaName;
  final List<String> images;
  final String originalText;
  final String stats;
  final int seasonId;
  final int epId;
  final int commentType;
  final String commentOid;
  final int forwardCount;
  final int commentCount;
  final int likeCount;
  final bool liked;
  final DynamicItem? original;
  final List<BiliJumpUrlItem> biliJumpUrls;

  bool get isVideo => bvid.isNotEmpty;
  bool get isLive => roomId > 0;
  bool get isPgc => seasonId > 0 || epId > 0;
  bool get hasMedia =>
      isVideo ||
      isLive ||
      images.isNotEmpty ||
      title.isNotEmpty ||
      original != null;

  DynamicItem copyWith({
    int? forwardCount,
    int? commentCount,
    int? likeCount,
    bool? liked,
  }) => DynamicItem(
    id: id,
    type: type,
    author: author,
    timeText: timeText,
    text: text,
    title: title,
    coverUrl: coverUrl,
    bvid: bvid,
    roomId: roomId,
    areaName: areaName,
    images: images,
    originalText: originalText,
    stats: stats,
    seasonId: seasonId,
    epId: epId,
    commentType: commentType,
    commentOid: commentOid,
    forwardCount: forwardCount ?? this.forwardCount,
    commentCount: commentCount ?? this.commentCount,
    likeCount: likeCount ?? this.likeCount,
    liked: liked ?? this.liked,
    original: original,
    biliJumpUrls: biliJumpUrls,
  );

  factory DynamicItem.fromJson(Map<String, dynamic> json, {int depth = 0}) {
    final modules = json['modules'] is Map
        ? Map<String, dynamic>.from(json['modules'] as Map)
        : const <String, dynamic>{};
    final authorJson = modules['module_author'] is Map
        ? Map<String, dynamic>.from(modules['module_author'] as Map)
        : const <String, dynamic>{};
    final dynamicModule = modules['module_dynamic'] is Map
        ? Map<String, dynamic>.from(modules['module_dynamic'] as Map)
        : const <String, dynamic>{};
    final major = dynamicModule['major'] is Map
        ? Map<String, dynamic>.from(dynamicModule['major'] as Map)
        : const <String, dynamic>{};
    final desc = dynamicModule['desc'] is Map
        ? Map<String, dynamic>.from(dynamicModule['desc'] as Map)
        : const <String, dynamic>{};
    final author = DynamicAuthor.fromJson(authorJson);
    final type = json['type']?.toString() ?? '';
    final basic = json['basic'] is Map
        ? Map<String, dynamic>.from(json['basic'] as Map)
        : const <String, dynamic>{};
    final statModule = modules['module_stat'] is Map
        ? Map<String, dynamic>.from(modules['module_stat'] as Map)
        : const <String, dynamic>{};
    final forwardStat = statModule['forward'];
    final commentStat = statModule['comment'];
    final likeStat = statModule['like'];
    final basicCommentType = asInt(basic['comment_type']);
    final commentType = basicCommentType > 0
        ? basicCommentType
        : switch (type) {
            'DYNAMIC_TYPE_AV' => 1,
            'DYNAMIC_TYPE_ARTICLE' => 12,
            'DYNAMIC_TYPE_DRAW' => 11,
            _ => 17,
          };
    final commentOid =
        basic['comment_id_str']?.toString() ??
        basic['comment_id']?.toString() ??
        json['id_str']?.toString() ??
        '';

    var text = stripHtml(desc['text']?.toString() ?? '');
    var title = '';
    var cover = '';
    var bvid = '';
    var seasonId = 0;
    var epId = 0;
    var roomId = 0;
    var areaName = '';
    final images = <String>[];
    var stats = '';
    var originalText = '';
    final jumpUrlItems = <BiliJumpUrlItem>[];
    jumpUrlItems.addAll(parseDynamicRichTextJumpUrls(desc));
    var forwardCount = forwardStat is Map ? asInt(forwardStat['count']) : 0;
    var commentCount = commentStat is Map ? asInt(commentStat['count']) : 0;
    var likeCount = likeStat is Map ? asInt(likeStat['count']) : 0;
    var liked = likeStat is Map && asInt(likeStat['status']) == 1;

    final archive = major['archive'];
    if (archive is Map) {
      final value = Map<String, dynamic>.from(archive);
      bvid = value['bvid']?.toString() ?? '';
      title = stripHtml(value['title']?.toString() ?? '');
      cover = normalizeMediaUrl(value['cover']?.toString() ?? '');
      final stat = value['stat'];
      if (stat is Map) {
        final play = asInt(stat['play']);
        final danmaku = asInt(stat['danmaku']);
        stats = [
          if (play > 0) '${formatCount(play)} 播放',
          if (danmaku > 0) '${formatCount(danmaku)} 弹幕',
        ].join(' · ');
      }
    }

    final draw = major['draw'];
    if (draw is Map) {
      final items = draw['items'];
      if (items is List) {
        for (final item in items.take(9)) {
          if (item is Map && images.length < 9) {
            final url = normalizeMediaUrl(item['src']?.toString() ?? '');
            if (url.isNotEmpty) images.add(url);
          }
        }
      }
    }

    final opus = major['opus'];
    if (opus is Map) {
      final summary = opus['summary'];
      if (summary is Map) {
        jumpUrlItems.addAll(
          parseDynamicRichTextJumpUrls(Map<String, dynamic>.from(summary)),
        );
      }
      if (summary is Map && text.isEmpty) {
        text = stripHtml(summary['text']?.toString() ?? '');
      }
      if (title.isEmpty) {
        title = stripHtml(opus['title']?.toString() ?? '');
      }
      final pics = opus['pics'];
      if (pics is List) {
        for (final item in pics.take(9)) {
          if (item is Map && images.length < 9) {
            final url = normalizeMediaUrl(item['url']?.toString() ?? '');
            if (url.isNotEmpty) images.add(url);
          }
        }
      }
    }

    final live = major['live'];
    if (live is Map) {
      roomId = asInt(live['room_id'] ?? live['roomid']);
      title = stripHtml(
        (live['title'] ?? live['desc_first'])?.toString() ?? title,
      );
      cover = normalizeMediaUrl(
        (live['cover'] ?? live['cover_url'])?.toString() ?? cover,
      );
      areaName = stripHtml(live['area_name']?.toString() ?? '');
    }

    final liveRcmd = major['live_rcmd'];
    if (liveRcmd is Map) {
      final content = liveRcmd['content'];
      if (content is String && content.isNotEmpty) {
        try {
          final decoded = jsonDecode(content);
          final playInfo = decoded is Map && decoded['live_play_info'] is Map
              ? Map<String, dynamic>.from(decoded['live_play_info'] as Map)
              : decoded is Map
              ? Map<String, dynamic>.from(decoded)
              : const <String, dynamic>{};
          roomId = asInt(playInfo['room_id'] ?? playInfo['roomid']);
          title = stripHtml(playInfo['title']?.toString() ?? title);
          cover = normalizeMediaUrl(
            (playInfo['cover'] ?? playInfo['cover_url'])?.toString() ?? cover,
          );
          areaName = stripHtml(
            (playInfo['area_name'] ?? playInfo['area_text'])?.toString() ??
                areaName,
          );
        } catch (_) {
          // Keep the surrounding dynamic text when the embedded JSON is
          // truncated or uses an unknown schema.
        }
      }
    }

    final article = major['article'];
    if (article is Map) {
      title = stripHtml(article['title']?.toString() ?? title);
      final covers = article['covers'];
      if (covers is List && covers.isNotEmpty) {
        cover = normalizeMediaUrl(covers.first.toString());
      }
    }

    final pgc = major['pgc'];
    if (pgc is Map) {
      title = stripHtml(pgc['title']?.toString() ?? title);
      cover = normalizeMediaUrl(pgc['cover']?.toString() ?? cover);
      seasonId = asInt(
        pgc['season_id'] ?? pgc['seasonId'] ?? pgc['ssid'] ?? pgc['ss_id'],
      );
      epId = asInt(pgc['ep_id'] ?? pgc['epid'] ?? pgc['epId']);
      final jumpUrl = pgc['jump_url']?.toString() ?? '';
      if (seasonId <= 0 || epId <= 0) {
        final ss = RegExp(r'ss(\d+)', caseSensitive: false).firstMatch(jumpUrl);
        final ep = RegExp(r'ep(\d+)', caseSensitive: false).firstMatch(jumpUrl);
        if (seasonId <= 0) seasonId = int.tryParse(ss?.group(1) ?? '') ?? 0;
        if (epId <= 0) epId = int.tryParse(ep?.group(1) ?? '') ?? 0;
      }
    }

    final common = major['common'];
    if (common is Map) {
      if (title.isEmpty) {
        title = stripHtml(common['title']?.toString() ?? '');
      }
      if (text.isEmpty) {
        text = stripHtml(
          (common['desc'] ?? common['summary'])?.toString() ?? '',
        );
      }
      if (cover.isEmpty) {
        cover = normalizeMediaUrl(common['cover']?.toString() ?? '');
      }
    }

    final additional = dynamicModule['additional'];
    if (additional is Map && (text.isEmpty || title.isEmpty)) {
      final common = additional['common'];
      if (common is Map) {
        if (title.isEmpty) {
          title = stripHtml(common['title']?.toString() ?? '');
        }
        if (text.isEmpty) {
          text = stripHtml(
            (common['desc'] ?? common['summary'])?.toString() ?? '',
          );
        }
        if (cover.isEmpty) {
          cover = normalizeMediaUrl(common['cover']?.toString() ?? '');
        }
      }
    }

    DynamicItem? original;
    final orig = json['orig'];
    if (orig is Map && depth < 2) {
      final parsed = DynamicItem.fromJson(
        Map<String, dynamic>.from(orig),
        depth: depth + 1,
      );
      if (parsed.id.isNotEmpty) original = parsed;
      originalText = [
        parsed.text,
        parsed.title,
      ].where((value) => value.isNotEmpty).join(' · ');
    }

    return DynamicItem(
      id: json['id_str']?.toString() ?? '',
      type: type,
      author: author,
      timeText: authorJson['pub_time']?.toString() ?? '',
      text: text,
      title: title,
      coverUrl: cover,
      bvid: bvid,
      roomId: roomId,
      areaName: areaName,
      images: images,
      originalText: originalText,
      stats: stats,
      seasonId: seasonId,
      epId: epId,
      commentType: commentType,
      commentOid: commentOid,
      forwardCount: forwardCount,
      commentCount: commentCount,
      likeCount: likeCount,
      liked: liked,
      original: original,
      biliJumpUrls: _dedupeJumpUrls(jumpUrlItems),
    );
  }
}

List<BiliJumpUrlItem> parseDynamicRichTextJumpUrls(Map<String, dynamic> desc) {
  final rawNodes = desc['rich_text_nodes'];
  if (rawNodes is! List) return const <BiliJumpUrlItem>[];
  final items = <BiliJumpUrlItem>[];
  for (final raw in rawNodes) {
    if (raw is! Map) continue;
    final rawJump = raw['jump_url']?.toString().trim() ?? '';
    if (rawJump.isEmpty) continue;
    final text = stripHtml(
      (raw['text'] ?? raw['orig_text'] ?? '').toString(),
    );
    if (text.isEmpty) continue;
    final url = normalizeBiliJumpUrl(rawJump);
    if (!url.toLowerCase().startsWith('http://') &&
        !url.toLowerCase().startsWith('https://')) {
      continue;
    }
    final type = raw['type']?.toString() ?? '';
    // `RICH_TEXT_NODE_TYPE_WORD` topic nodes point at search results; keep
    // them as searchable nodes only when they carry a search keyword and let
    // regular text stay plain.
    if (type == 'RICH_TEXT_NODE_TYPE_WORD') {
      final isSearchTarget =
          url.contains('search.bilibili.com') ||
          BiliJumpUrlItem(
            rawKey: text,
            title: text,
            url: url,
            prefixIconUrl: '',
            isWordSearch: true,
          ).isUsable;
      if (!isSearchTarget) continue;
    }
    final rawWordSearch =
        raw['is_word_search'] ??
        raw['isWordSearch'] ??
        (raw['extra'] is Map
            ? ((raw['extra'] as Map)['is_word_search'] ??
                (raw['extra'] as Map)['isWordSearch'])
            : null);
    final bool isWordSearch;
    if (rawWordSearch is bool) {
      isWordSearch = rawWordSearch;
    } else if (rawWordSearch is num) {
      isWordSearch = rawWordSearch != 0;
    } else if (rawWordSearch != null) {
      final value = rawWordSearch.toString().trim().toLowerCase();
      isWordSearch = value == 'true' || value == '1';
    } else {
      isWordSearch = false;
    }
    final item = BiliJumpUrlItem(
      rawKey: text,
      title: text,
      url: url,
      prefixIconUrl: normalizeMediaUrl(
        (raw['prefix_icon'] ?? raw['prefix_icon_url'] ?? '').toString(),
      ),
      isWordSearch: isWordSearch,
    );
    if (!item.isUsable) continue;
    items.add(item);
  }
  return items;
}

List<BiliJumpUrlItem> _dedupeJumpUrls(List<BiliJumpUrlItem> items) {
  if (items.isEmpty) return const <BiliJumpUrlItem>[];
  final seen = <String>{};
  final result = <BiliJumpUrlItem>[];
  for (final item in items) {
    if (!item.isUsable) continue;
    if (!seen.add('${item.rawKey}\u0000${item.url}')) continue;
    result.add(item);
  }
  result.sort((a, b) => b.rawKey.length.compareTo(a.rawKey.length));
  return List.unmodifiable(result);
}

class DynamicFeedPage {
  const DynamicFeedPage({
    required this.items,
    required this.offset,
    required this.hasMore,
    this.updateNum = 0,
  });

  final List<DynamicItem> items;
  final String offset;
  final bool hasMore;
  final int updateNum;
}
