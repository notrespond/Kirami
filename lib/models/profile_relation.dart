import '../core/content/content_text.dart';

/// A follow/fan row from `/x/relation/followings`, `/x/relation/fans` or
/// `/x/relation/tag`.
class ProfileRelationUser {
  const ProfileRelationUser({
    required this.mid,
    required this.name,
    required this.face,
    required this.sign,
    required this.attribute,
    this.special = false,
    this.officialType = -1,
    this.officialDesc = '',
    this.vipStatus = 0,
    this.vipType = 0,
  });

  final int mid;
  final String name;
  final String face;
  final String sign;

  /// 0 = 未关注, 2 = 已关注, 6 = 互相关注, 128 = 已拉黑.
  final int attribute;
  final bool special;
  final int officialType;
  final String officialDesc;
  final int vipStatus;
  final int vipType;

  bool get isMutual => attribute == 6;

  bool get isFollowing => attribute == 2 || attribute == 6;

  bool get isVip => vipStatus == 1;

  bool get isVerified => officialType >= 0;

  ProfileRelationUser copyWith({int? attribute}) => ProfileRelationUser(
    mid: mid,
    name: name,
    face: face,
    sign: sign,
    attribute: attribute ?? this.attribute,
    special: special,
    officialType: officialType,
    officialDesc: officialDesc,
    vipStatus: vipStatus,
    vipType: vipType,
  );

  factory ProfileRelationUser.fromJson(Map<String, dynamic> json) {
    final official = json['official_verify'];
    final vip = json['vip'];
    return ProfileRelationUser(
      mid: asInt(json['mid']),
      name: stripHtml(json['uname']?.toString() ?? ''),
      face: normalizeMediaUrl(json['face']?.toString() ?? ''),
      sign: stripHtml(json['sign']?.toString() ?? ''),
      attribute: asInt(json['attribute']),
      special: asInt(json['special']) == 1,
      officialType: official is Map ? asInt(official['type']) : -1,
      officialDesc: official is Map
          ? official['desc']?.toString() ?? ''
          : '',
      vipStatus: vip is Map ? asInt(vip['vipStatus']) : 0,
      vipType: vip is Map ? asInt(vip['vipType']) : 0,
    );
  }
}

class ProfileRelationPage {
  const ProfileRelationPage({
    required this.items,
    required this.total,
    required this.hasMore,
    this.error,
  });

  final List<ProfileRelationUser> items;
  final int total;
  final bool hasMore;
  final String? error;
}

class ProfileRelationTag {
  const ProfileRelationTag({
    required this.tagId,
    required this.name,
    required this.count,
  });

  final int tagId;
  final String name;
  final int count;

  bool get isSpecial => tagId == -10;

  factory ProfileRelationTag.fromJson(Map<String, dynamic> json) =>
      ProfileRelationTag(
        tagId: asInt(json['tagid']),
        name: stripHtml(json['name']?.toString() ?? ''),
        count: asInt(json['count']),
      );
}
