/// Bilibili space privacy fields confirmed against a real logged-in
/// `GET /x/space/privacy` response. Value `1` = public, `0` = hidden.
enum ProfilePrivacyField {
  favVideo('fav_video', '公开我的收藏'),
  bangumi('bangumi', '公开我的追番追剧'),
  groups('groups', '公开我的关注列表'),
  likesVideo('likes_video', '公开最近点赞的视频'),
  coinsVideo('coins_video', '公开最近投币的视频'),
  playedGame('played_game', '公开最近玩过的游戏');

  const ProfilePrivacyField(this.field, this.label);

  final String field;
  final String label;
}

class ProfilePrivacySettings {
  const ProfilePrivacySettings(this.values);

  final Map<String, bool> values;

  bool valueOf(ProfilePrivacyField field) => values[field.field] ?? false;

  ProfilePrivacySettings copyWithField(String field, bool value) =>
      ProfilePrivacySettings({...values, field: value});

  factory ProfilePrivacySettings.fromJson(Map<String, dynamic> json) {
    final values = <String, bool>{};
    for (final field in ProfilePrivacyField.values) {
      final raw = json[field.field];
      values[field.field] = switch (raw) {
        bool v => v,
        num v => v != 0,
        String v => v == '1' || v == 'true',
        _ => false,
      };
    }
    return ProfilePrivacySettings(values);
  }
}
