import '../core/content/content_text.dart';

/// Whether [value] is a real HTTP(S) image URL rather than a literal kaomoji
/// string (Bilibili type-4 emote packages put the kaomoji itself in `url`).
bool isCommentEmoteImageUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}

final RegExp _biliJumpTokenPattern = RegExp(
  r'^(?:BV[0-9A-Za-z]{10}|av\d+|ss\d+|ep\d+|cv\d+)$',
  caseSensitive: false,
);

bool _looksLikeBiliUrl(String value) {
  final lower = value.trim().toLowerCase();
  if (lower.isEmpty) return false;
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('//')) {
    return true;
  }
  return lower.contains('bilibili.com') ||
      lower.contains('b23.tv') ||
      lower.contains('biligame.com');
}

bool isBiliJumpToken(String rawKey) =>
    _biliJumpTokenPattern.hasMatch(rawKey.trim());

bool isBiliIndexableJumpKey(String rawKey) {
  final key = rawKey.trim();
  if (key.isEmpty) return false;
  if (_looksLikeBiliUrl(key)) return true;
  return isBiliJumpToken(key);
}

bool _looksLikeBiliSearchUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  if (uri.host.toLowerCase() != 'search.bilibili.com') return false;
  return (uri.queryParameters['keyword'] ??
          uri.queryParameters['q'] ??
          '')
      .trim()
      .isNotEmpty;
}

String normalizeBiliJumpUrl(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '';
  if (value.startsWith('//')) return 'https:$value';
  final lower = value.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return value;
  }
  if (_looksLikeBiliUrl(value)) return 'https://$value';
  return value;
}

/// Structured Bilibili `content.jump_url` entry.
class BiliJumpUrlItem {
  const BiliJumpUrlItem({
    required this.rawKey,
    required this.title,
    required this.url,
    required this.prefixIconUrl,
    required this.isWordSearch,
  });

  final String rawKey;
  final String title;
  final String url;
  final String prefixIconUrl;
  final bool isWordSearch;

  /// Word-search entries are clickable whenever their target URL carries a
  /// usable search keyword (e.g. `search.bilibili.com/all?keyword=...`).
  bool get isUsable =>
      rawKey.trim().isNotEmpty &&
      url.trim().isNotEmpty &&
      (!isWordSearch ||
          isBiliIndexableJumpKey(rawKey) ||
          _looksLikeBiliSearchUrl(url));

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BiliJumpUrlItem &&
          rawKey == other.rawKey &&
          title == other.title &&
          url == other.url &&
          prefixIconUrl == other.prefixIconUrl &&
          isWordSearch == other.isWordSearch;

  @override
  int get hashCode =>
      Object.hash(rawKey, title, url, prefixIconUrl, isWordSearch);

  @override
  String toString() =>
      'BiliJumpUrlItem(rawKey: $rawKey, title: $title, url: $url, '
      'prefixIconUrl: $prefixIconUrl, isWordSearch: $isWordSearch)';
}

List<BiliJumpUrlItem> parseBiliJumpUrls(Object? rawJump) {
  if (rawJump is! Map) return const <BiliJumpUrlItem>[];
  final items = <BiliJumpUrlItem>[];
  final seen = <String>{};
  for (final entry in rawJump.entries) {
    final rawKey = entry.key.toString().trim();
    if (rawKey.isEmpty) continue;
    final value = entry.value;
    if (value is! Map) continue;
    final title = stripHtml(value['title']?.toString() ?? '');
    var url = '';
    for (final field in const ['pc_url', 'url', 'web_url', 'jump_url']) {
      final candidate = normalizeBiliJumpUrl(value[field]?.toString() ?? '');
      final lower = candidate.toLowerCase();
      if (lower.startsWith('http://') || lower.startsWith('https://')) {
        url = candidate;
        break;
      }
    }
    if (url.isEmpty && _looksLikeBiliUrl(rawKey)) {
      url = normalizeBiliJumpUrl(rawKey);
    }
    if (url.isEmpty) continue;
    final prefixIconUrl = normalizeMediaUrl(
      (value['prefix_icon'] ?? value['prefix_icon_url'] ?? '').toString(),
    );
    final extra = value['extra'];
    final extraMap = extra is Map ? extra : null;
    final rawWordSearch =
        value['is_word_search'] ??
        value['isWordSearch'] ??
        extraMap?['is_word_search'] ??
        extraMap?['isWordSearch'];
    final bool isWordSearch;
    if (rawWordSearch is bool) {
      isWordSearch = rawWordSearch;
    } else if (rawWordSearch is num) {
      isWordSearch = rawWordSearch != 0;
    } else {
      final text = rawWordSearch?.toString().trim().toLowerCase() ?? '';
      isWordSearch = text == 'true' || text == '1';
    }
    final item = BiliJumpUrlItem(
      rawKey: rawKey,
      title: title,
      url: url,
      prefixIconUrl: prefixIconUrl,
      isWordSearch: isWordSearch,
    );
    if (!item.isUsable) continue;
    if (!seen.add('$rawKey\u0000$url')) continue;
    items.add(item);
  }
  items.sort((a, b) => b.rawKey.length.compareTo(a.rawKey.length));
  return List.unmodifiable(items);
}

class CommentEmote {
  const CommentEmote({
    required this.key,
    required this.url,
    required this.width,
    required this.height,
  });

  final String key;
  final String url;
  final int width;
  final int height;

  bool get isImage => isCommentEmoteImageUrl(url);

  factory CommentEmote.fromJson(String key, Map<String, dynamic> json) {
    final meta = json['meta'];
    final size = meta is Map ? meta['size'] : null;
    var width = 24;
    var height = 24;
    if (size is List && size.isNotEmpty) {
      width = asInt(size.first, fallback: 24);
      height = size.length > 1 ? asInt(size[1], fallback: width) : width;
    } else {
      final tier = asInt(size);
      if (tier >= 2) {
        width = 40;
        height = 40;
      }
    }
    return CommentEmote(
      key: key,
      url: normalizeMediaUrl(json['url']?.toString() ?? ''),
      width: width,
      height: height,
    );
  }
}

class CommentEmotePackage {
  const CommentEmotePackage({
    required this.id,
    required this.text,
    required this.url,
    required this.type,
    required this.emotes,
  });

  final int id;
  final String text;
  final String url;
  final int type;
  final List<CommentEmote> emotes;

  bool get hasImageLogo => isCommentEmoteImageUrl(url);

  static List<CommentEmotePackage> listFromPanelData(Map<String, dynamic> data) {
    final rawPackages = data['packages'];
    if (rawPackages is! List) return const [];
    final result = <CommentEmotePackage>[];
    for (final pkg in rawPackages) {
      if (pkg is! Map) continue;
      final pkgMap = Map<String, dynamic>.from(pkg);
      final rawEmotes = pkgMap['emote'];
      final emotes = <CommentEmote>[];
      if (rawEmotes is List) {
        for (final entry in rawEmotes) {
          if (entry is! Map) continue;
          final entryMap = Map<String, dynamic>.from(entry);
          final key = entryMap['text']?.toString() ?? '';
          if (key.isEmpty) continue;
          emotes.add(CommentEmote.fromJson(key, entryMap));
        }
      }
      if (emotes.isEmpty) continue;
      result.add(
        CommentEmotePackage(
          id: asInt(pkgMap['id']),
          text: pkgMap['text']?.toString().trim() ?? '',
          url: normalizeMediaUrl(pkgMap['url']?.toString() ?? ''),
          type: asInt(pkgMap['type']),
          emotes: emotes,
        ),
      );
    }
    return result;
  }
}

class CommentPicture {
  const CommentPicture({
    required this.url,
    required this.width,
    required this.height,
  });

  final String url;
  final int width;
  final int height;

  factory CommentPicture.fromJson(Map<String, dynamic> json) => CommentPicture(
    url: normalizeMediaUrl(
      (json['img_src'] ?? json['imgSrc'])?.toString() ?? '',
    ),
    width: asInt(json['img_width']),
    height: asInt(json['img_height']),
  );
}

class CommentItem {
  const CommentItem({
    required this.rpid,
    required this.root,
    required this.parent,
    required this.mid,
    required this.uname,
    required this.avatarUrl,
    required this.message,
    required this.emotes,
    required this.pictures,
    required this.likeCount,
    required this.replyCount,
    required this.createdAt,
    required this.previewReplies,
    this.memberLevel = 0,
    this.isVip = false,
    this.isSeniorMember = false,
    this.memberSign = '',
    this.officialVerified = false,
    this.upLiked = false,
    this.upReplied = false,
    this.liked = false,
    this.disliked = false,
    this.pinned = false,
    this.timeLabel,
    this.location,
    this.jumpUrls = const [],
    this.biliJumpUrls = const [],
  });

  final int rpid;
  final int root;
  final int parent;
  final int mid;
  final String uname;
  final String avatarUrl;
  final String message;
  final List<CommentEmote> emotes;
  final List<CommentPicture> pictures;
  final int likeCount;
  final int replyCount;
  final DateTime createdAt;
  final List<CommentItem> previewReplies;
  final int memberLevel;
  final bool isVip;
  final bool isSeniorMember;
  final String memberSign;
  final bool officialVerified;
  final bool upLiked;
  final bool upReplied;
  final bool liked;
  final bool disliked;
  final bool pinned;
  final String? timeLabel;

  /// IP region as returned by `reply_control.location`, e.g. `IP属地：辽宁`.
  final String? location;

  /// Extracted hyperlink URLs from `content.jump_url` when Bilibili folds
  /// raw links into rich metadata.
  final List<String> jumpUrls;

  /// Structured `content.jump_url` entries rendered as inline titled links.
  final List<BiliJumpUrlItem> biliJumpUrls;

  CommentItem copyWith({
    int? likeCount,
    int? replyCount,
    bool? liked,
    bool? disliked,
    bool? upReplied,
    List<CommentItem>? previewReplies,
    List<CommentEmote>? emotes,
    List<BiliJumpUrlItem>? biliJumpUrls,
  }) => CommentItem(
    rpid: rpid,
    root: root,
    parent: parent,
    mid: mid,
    uname: uname,
    avatarUrl: avatarUrl,
    message: message,
    emotes: emotes ?? this.emotes,
    pictures: pictures,
    likeCount: likeCount ?? this.likeCount,
    replyCount: replyCount ?? this.replyCount,
    createdAt: createdAt,
    previewReplies: previewReplies ?? this.previewReplies,
    memberLevel: memberLevel,
    isVip: isVip,
    isSeniorMember: isSeniorMember,
    memberSign: memberSign,
    officialVerified: officialVerified,
    upLiked: upLiked,
    upReplied: upReplied ?? this.upReplied,
    liked: liked ?? this.liked,
    disliked: disliked ?? this.disliked,
    pinned: pinned,
    timeLabel: timeLabel,
    location: location,
    jumpUrls: jumpUrls,
    biliJumpUrls: biliJumpUrls ?? this.biliJumpUrls,
  );

  factory CommentItem.fromJson(Map<String, dynamic> json) {
    final member = json['member'];
    final content = json['content'];
    final emotes = <CommentEmote>[];
    final pictures = <CommentPicture>[];
    final jumpUrls = <String>[];
    final biliJumpUrls = <BiliJumpUrlItem>[];
    var message = '';
    if (content is Map) {
      message = (content['message'] ?? content['members']?.toString() ?? '')
          .toString();
      final rawEmotes = content['emote'];
      if (rawEmotes is Map) {
        for (final entry in rawEmotes.entries) {
          if (entry.value is Map<String, dynamic>) {
            emotes.add(
              CommentEmote.fromJson(
                entry.key.toString(),
                entry.value as Map<String, dynamic>,
              ),
            );
          }
        }
      }
      final rawPictures = content['pictures'];
      if (rawPictures is List) {
        for (final picture in rawPictures) {
          if (picture is Map<String, dynamic>) {
            pictures.add(CommentPicture.fromJson(picture));
          }
        }
      }
      final rawJump = content['jump_url'];
      biliJumpUrls.addAll(parseBiliJumpUrls(rawJump));
      if (rawJump is Map) {
        final seenJump = <String>{};
        void addJump(Object? candidate) {
          final text = candidate?.toString().trim() ?? '';
          if (text.isEmpty || !seenJump.add(text)) return;
          jumpUrls.add(text);
        }

        for (final entry in rawJump.entries) {
          if (entry.value is Map) {
            final valueMap = entry.value as Map;
            addJump(valueMap['pc_url']);
            addJump(valueMap['url']);
          }
          final key = entry.key.toString().trim();
          if (key.startsWith('http://') || key.startsWith('https://')) {
            addJump(key);
          }
        }
      }
    }
    final previews = <CommentItem>[];
    final replies = json['replies'];
    if (replies is List) {
      for (final reply in replies) {
        if (reply is Map<String, dynamic>) {
          previews.add(CommentItem.fromJson(reply));
        }
      }
    }
    final rpid = asInt(json['rpid']);
    final levelInfo = member is Map ? member['level_info'] : null;
    final vip = member is Map ? member['vip'] : null;
    final official = member is Map ? member['official_verify'] : null;
    final officialType = official is Map
        ? asInt(official['type'], fallback: -1)
        : -1;
    final officialDesc = official is Map
        ? official['desc']?.toString().trim() ?? ''
        : '';
    final upAction = json['up_action'];
    final control = json['reply_control'];
    return CommentItem(
      rpid: rpid,
      root: asInt(json['root'], fallback: rpid),
      parent: asInt(json['parent']),
      mid: member is Map ? asInt(member['mid']) : 0,
      uname: member is Map ? member['uname']?.toString() ?? '' : '',
      avatarUrl: member is Map
          ? normalizeMediaUrl(member['avatar']?.toString() ?? '')
          : '',
      message: message,
      emotes: emotes,
      pictures: pictures,
      likeCount: asInt(json['like']),
      replyCount: asInt(json['rcount']),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        asInt(json['ctime']) * 1000,
      ),
      previewReplies: previews,
      memberLevel: levelInfo is Map ? asInt(levelInfo['current_level']) : 0,
      isVip: vip is Map && asInt(vip['vipStatus']) == 1,
      isSeniorMember:
          member is Map &&
          (member['is_senior_member'] == 1 ||
              member['is_senior_member'] == true),
      memberSign: member is Map ? member['sign']?.toString().trim() ?? '' : '',
      officialVerified: officialType >= 0 || officialDesc.isNotEmpty,
      upLiked:
          upAction is Map &&
          (upAction['like'] == true || asInt(upAction['like']) == 1),
      upReplied:
          upAction is Map &&
          (upAction['reply'] == true || asInt(upAction['reply']) == 1),
      liked: asInt(json['action']) == 1,
      disliked: asInt(json['action']) == 2,
      pinned:
          control is Map &&
          (control['is_up_top'] == true || asInt(control['is_up_top']) == 1),
      timeLabel: control is Map ? control['time_desc']?.toString() : null,
      location: control is Map ? control['location']?.toString() : null,
      jumpUrls: List.unmodifiable(jumpUrls),
      biliJumpUrls: List.unmodifiable(biliJumpUrls),
    );
  }
}

class CommentFeedPage {
  const CommentFeedPage({
    required this.comments,
    required this.nextOffset,
    required this.isEnd,
    required this.allCount,
  });

  final List<CommentItem> comments;
  final String? nextOffset;
  final bool isEnd;
  final int allCount;

  /// Extracts the pagination cursor from `/x/v2/reply/wbi/main`'s `cursor` map,
  /// preferring `cursor.pagination_reply.next_offset` used by modern WBI responses.
  static String? extractNextOffset(Object? rawCursor) {
    if (rawCursor is! Map) return null;
    if (rawCursor['is_end'] == true) return null;
    final paginationReply = rawCursor['pagination_reply'];
    if (paginationReply is Map) {
      final replyOffset =
          paginationReply['next_offset']?.toString().trim() ?? '';
      if (replyOffset.isNotEmpty) return replyOffset;
    }
    final next = asInt(rawCursor['next']);
    return next > 0 ? next.toString() : null;
  }
}

class CommentRepliesPage {
  const CommentRepliesPage({
    required this.replies,
    required this.page,
    required this.size,
    required this.count,
  });

  final List<CommentItem> replies;
  final int page;
  final int size;
  final int count;

  bool get hasMore => page * size < count;
}
