import '../models/anime_subject_detail.dart';

/// 番剧详情页默认展示的核心主创职位。
///
/// 只做精确匹配：例如「总作画监督」保留，「作画监督」过滤。
const animeFeaturedStaffRoles = <String>{
  '原作',
  '导演',
  '监督',
  '总导演',
  '系列构成',
  '脚本',
  '人物设定',
  '总作画监督',
  '音乐',
  '音响监督',
  '动画制作',
  '出品',
};

/// Bangumi 偶尔返回日文/繁体职位名；它们是白名单职位的同义写法，不能因为
/// 字面不同就把核心主创过滤掉。仍然使用精确匹配，避免「作画监督」误伤。
const _featuredStaffRoleAliases = <String>{
  '監督',
  '総監督',
  'シリーズ構成',
  'キャラクターデザイン',
  '総作画監督',
  '音楽',
  'アニメーション制作',
};

/// 每个职位在详情页默认最多展示的人数。
const animeStaffPreviewLimit = 4;

bool _isFeaturedRole(String role) {
  final value = role.trim();
  return animeFeaturedStaffRoles.contains(value) ||
      _featuredStaffRoleAliases.contains(value);
}

/// 过滤出白名单内的核心主创职位，保持接口返回顺序。
List<AnimeStaffGroup> animeFeaturedStaffGroups(List<AnimeStaffGroup> groups) =>
    [
      for (final group in groups)
        if (_isFeaturedRole(group.role)) group,
    ];

/// 生成默认视图中的职位人名摘要。
///
/// 超过 [limit] 人时截断并附带该职位总人数，例如
/// `人名1 / 人名2 / 人名3 / 人名4 等 6 人`。
String animeStaffPreviewText(
  AnimeStaffGroup group, {
  int limit = animeStaffPreviewLimit,
}) {
  final names = group.names;
  if (names.isEmpty) return '';
  if (names.length <= limit) return names.join(' / ');
  return '${names.take(limit).join(' / ')} 等 ${names.length} 人';
}

/// 完整名单中的总人次，与弹窗展示的姓名条目数一致。
int animeStaffTotalMembers(List<AnimeStaffGroup> groups) {
  var total = 0;
  for (final group in groups) {
    total += group.names.length;
  }
  return total;
}

/// 默认视图是否隐藏了制作人员。
///
/// 存在非白名单职位，或白名单职位超过预览上限时返回 true。
bool animeStaffHasCollapsed(List<AnimeStaffGroup> groups) {
  for (final group in groups) {
    if (group.names.isEmpty) continue;
    if (!_isFeaturedRole(group.role)) return true;
    if (group.names.length > animeStaffPreviewLimit) return true;
  }
  return false;
}
