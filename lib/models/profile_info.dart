import 'dynamic_item.dart';
import 'video_summary.dart';
import 'bangumi_channel.dart';
import '../core/content/content_text.dart';

class ProfileInfo {
  const ProfileInfo({
    required this.mid,
    required this.name,
    required this.face,
    required this.sign,
    required this.level,
    required this.isVip,
    required this.vipLabel,
    required this.following,
    required this.followingCount,
    required this.follower,
    required this.likeCount,
    required this.archiveCount,
    this.ipLocation,
    this.isSeniorMember = false,
    this.topPhoto = '',
  });

  final int mid;
  final String name;
  final String face;
  final String sign;
  final int level;
  final bool isVip;
  final String vipLabel;
  final bool following;
  final int followingCount;
  final int follower;
  final int likeCount;
  final int archiveCount;
  final String? ipLocation;
  final bool isSeniorMember;

  /// Bilibili space banner (`top_photo`). Empty means the account has none.
  final String topPhoto;

  factory ProfileInfo.fromAccInfo(Map<String, dynamic> data, {int? mid}) {
    final level = data['level'];
    final vip = data['vip'];
    final vipStatus = vip is Map ? asInt(vip['status'] ?? vip['vipStatus']) : 0;
    final vipType = vip is Map ? asInt(vip['type'] ?? vip['vipType']) : 0;
    final topPhotoV2 = data['top_photo_v2'];
    return ProfileInfo(
      mid: asInt(data['mid']) == 0 ? mid ?? 0 : asInt(data['mid']),
      name: stripHtml(data['name']?.toString() ?? ''),
      face: normalizeMediaUrl(data['face']?.toString() ?? ''),
      sign: stripHtml(data['sign']?.toString() ?? ''),
      level: level is Map ? asInt(level['current_level']) : asInt(level),
      isVip: vipStatus == 1,
      vipLabel: vipStatus == 1 ? (vipType == 2 ? '年度大会员' : '大会员') : '未开通大会员',
      following: data['is_followed'] == true,
      followingCount: asInt(data['following'] ?? data['attention']),
      follower: asInt(data['follower'] ?? data['fans']),
      likeCount: asInt(data['likes'] ?? data['like_num']),
      archiveCount: asInt(data['archive_count']),
      ipLocation: data['ip_location']?.toString(),
      isSeniorMember: _senior(data),
      topPhoto: _firstSpaceBannerUrl([
        topPhotoV2 is Map ? topPhotoV2['l_img'] : null,
        topPhotoV2 is Map ? topPhotoV2['l_200h_img'] : null,
        data['top_photo'],
      ]),
    );
  }

  /// Uses card statistics without replacing the richer acc/info identity.
  ProfileInfo withCardStats(Map<String, dynamic> data) {
    final card = ProfileInfo.fromCard(data);
    return ProfileInfo(
      mid: mid > 0 ? mid : card.mid,
      name: name.isEmpty ? card.name : name,
      face: face.isEmpty ? card.face : face,
      sign: sign.isEmpty ? card.sign : sign,
      level: level > 0 ? level : card.level,
      isVip: isVip || card.isVip,
      vipLabel: isVip ? vipLabel : card.vipLabel,
      following: card.following,
      followingCount: card.followingCount,
      follower: card.follower,
      likeCount: card.likeCount,
      archiveCount: card.archiveCount,
      ipLocation: ipLocation ?? card.ipLocation,
      isSeniorMember: isSeniorMember || card.isSeniorMember,
      topPhoto: topPhoto.isNotEmpty ? topPhoto : card.topPhoto,
    );
  }

  factory ProfileInfo.fromCard(Map<String, dynamic> data) {
    final card = data['card'] is Map
        ? Map<String, dynamic>.from(data['card'] as Map)
        : const <String, dynamic>{};
    final levelInfo = card['level_info'];
    final vip = card['vip'];
    final vipStatus = vip is Map ? asInt(vip['vipStatus']) : 0;
    final vipType = vip is Map ? asInt(vip['vipType']) : 0;
    final space = data['space'];
    return ProfileInfo(
      mid: asInt(card['mid']),
      name: stripHtml(card['name']?.toString() ?? ''),
      face: normalizeMediaUrl(card['face']?.toString() ?? ''),
      sign: stripHtml(card['sign']?.toString() ?? ''),
      level: levelInfo is Map ? asInt(levelInfo['current_level']) : 0,
      isVip: vipStatus == 1,
      vipLabel: vipStatus == 1 ? (vipType == 2 ? '年度大会员' : '大会员') : '未开通大会员',
      following: data['following'] == true,
      followingCount: asInt(card['attention']),
      follower: asInt(data['follower']),
      likeCount: asInt(data['like_num']),
      archiveCount: asInt(data['archive_count']),
      ipLocation: (card['ip_location'] ?? data['ip_location'])?.toString(),
      isSeniorMember: _senior(data),
      topPhoto: _firstSpaceBannerUrl([
        space is Map ? space['l_img'] : null,
        space is Map ? space['s_img'] : null,
        space is Map ? space['cover'] : null,
        card['top_photo'],
      ]),
    );
  }
}

String _normalizeSpaceBannerUrl(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  if (value.isEmpty) return '';
  if (value.startsWith('bfs/')) {
    return 'https://i0.hdslb.com/$value';
  }
  if (value.startsWith('/bfs/')) {
    return 'https://i0.hdslb.com$value';
  }
  return normalizeMediaUrl(value);
}

String _firstSpaceBannerUrl(Iterable<Object?> candidates) {
  for (final candidate in candidates) {
    final url = _normalizeSpaceBannerUrl(candidate);
    if (url.isNotEmpty) return url;
  }
  return '';
}

bool _senior(Map<String, dynamic> json) =>
    json['is_senior_member'] == 1 || json['is_senior_member'] == true;

class ProfileVideoPage {
  const ProfileVideoPage({
    required this.items,
    required this.hasMore,
    required this.fallback,
  });

  final List<VideoSummary> items;
  final bool hasMore;
  final bool fallback;
}

class ProfileFavoriteFolder {
  const ProfileFavoriteFolder({
    required this.id,
    required this.title,
    required this.count,
    required this.coverUrl,
    required this.isPrivate,
    this.mid = 0,
    this.intro = '',
    this.attr = 2,
  });

  final int id;

  /// Owner mid. Zero when the API did not expose it (old fixtures/tests).
  final int mid;
  final String title;
  final String intro;
  final int count;
  final String coverUrl;
  final bool isPrivate;

  /// Bilibili folder attr bitfield: bit0 = private, bit1 = non-default folder.
  final int attr;

  /// The default folder cannot be deleted (`attr & 2 == 0`).
  bool get isDefault => (attr & 2) == 0;

  ProfileFavoriteFolder copyWith({
    int? id,
    int? mid,
    String? title,
    String? intro,
    int? count,
    String? coverUrl,
    bool? isPrivate,
    int? attr,
  }) {
    final nextAttr = attr ?? this.attr;
    return ProfileFavoriteFolder(
      id: id ?? this.id,
      mid: mid ?? this.mid,
      title: title ?? this.title,
      intro: intro ?? this.intro,
      count: count ?? this.count,
      coverUrl: coverUrl ?? this.coverUrl,
      isPrivate: isPrivate ?? (attr == null ? this.isPrivate : nextAttr & 1 == 1),
      attr: nextAttr,
    );
  }

  factory ProfileFavoriteFolder.fromJson(Map<String, dynamic> json) {
    final attr = asInt(json['attr']);
    return ProfileFavoriteFolder(
      id: asInt(json['id'] ?? json['fid']),
      mid: asInt(json['mid']),
      title: stripHtml(json['title']?.toString() ?? ''),
      intro: stripHtml(json['intro']?.toString() ?? ''),
      count: asInt(json['media_count']),
      coverUrl: normalizeMediaUrl(
        (json['cover'] ?? json['cover_image'])?.toString() ?? '',
      ),
      isPrivate: attr & 1 == 1,
      attr: attr,
    );
  }
}

/// A media entry that cannot be played (deleted/blocked) or is not a video.
class FavoriteMediaEntry {
  const FavoriteMediaEntry({
    required this.aid,
    required this.attr,
    required this.title,
    required this.bvid,
  });

  final int aid;
  final int attr;
  final String title;
  final String bvid;

  bool get isInvalid => attr != 0 || title == '已失效视频' || bvid.isEmpty;
}

class ProfileFavoritePage {
  const ProfileFavoritePage({
    required this.items,
    required this.hasMore,
    this.invalidItems = const [],
    this.totalCount = 0,
    this.title = '',
    this.intro = '',
    this.attr = 2,
    this.ownerMid = 0,
    this.hasInfo = false,
  });

  final List<VideoSummary> items;
  final List<FavoriteMediaEntry> invalidItems;
  final bool hasMore;
  final int totalCount;
  final String title;
  final String intro;
  final int attr;
  final int ownerMid;
  final bool hasInfo;

  bool get isPrivate => attr & 1 == 1;
  bool get isDefault => attr & 2 == 0;
}

class ProfileDynamicPage {
  const ProfileDynamicPage({required this.items, required this.hasMore});

  final List<DynamicItem> items;
  final bool hasMore;
}

class ProfileBangumiPage {
  const ProfileBangumiPage({
    required this.items,
    required this.error,
    this.total = 0,
    this.hasMore = false,
    this.type = 1,
    this.followStatus = 0,
  });

  final List<FollowedBangumi> items;
  final String? error;
  final int total;
  final bool hasMore;
  final int type;
  final int followStatus;
}

class ProfileUserSearchItem {
  const ProfileUserSearchItem({
    required this.mid,
    required this.name,
    required this.face,
    required this.sign,
  });

  final int mid;
  final String name;
  final String face;
  final String sign;

  factory ProfileUserSearchItem.fromJson(Map<String, dynamic> json) =>
      ProfileUserSearchItem(
        mid: asInt(json['mid'] ?? json['uid']),
        name: stripHtml((json['uname'] ?? json['name'])?.toString() ?? ''),
        face: normalizeMediaUrl(
          (json['upic'] ?? json['face'])?.toString() ?? '',
        ),
        sign: stripHtml(json['usign']?.toString() ?? ''),
      );
}
