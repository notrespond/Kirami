enum ProfileHeaderStyle { theme, charcoal, topPhoto }

extension ProfileHeaderStyleInfo on ProfileHeaderStyle {
  String get label => switch (this) {
    ProfileHeaderStyle.theme => '主题渐变',
    ProfileHeaderStyle.charcoal => '极简炭灰',
    ProfileHeaderStyle.topPhoto => '原始头图',
  };
}

enum ProfileGridDensity { standard, compact }

extension ProfileGridDensityInfo on ProfileGridDensity {
  String get label => switch (this) {
    ProfileGridDensity.standard => '标准',
    ProfileGridDensity.compact => '紧凑',
  };
}

const profileDefaultTabLabels = ['投稿视频', '动态', '收藏夹', '追番'];

/// Local-only personal-space display preferences. Kept separate from the
/// global [AppSettings] because they only affect the profile page.
class ProfilePreferences {
  const ProfilePreferences({
    this.defaultTab = 0,
    this.showUid = true,
    this.showIp = true,
    this.showStats = true,
    this.headerStyle = ProfileHeaderStyle.theme,
    this.density = ProfileGridDensity.standard,
  });

  /// 0 = 投稿视频, 1 = 动态, 2 = 收藏夹, 3 = 追番.
  final int defaultTab;
  final bool showUid;
  final bool showIp;
  final bool showStats;
  final ProfileHeaderStyle headerStyle;
  final ProfileGridDensity density;

  ProfilePreferences copyWith({
    int? defaultTab,
    bool? showUid,
    bool? showIp,
    bool? showStats,
    ProfileHeaderStyle? headerStyle,
    ProfileGridDensity? density,
  }) => ProfilePreferences(
    defaultTab: (defaultTab ?? this.defaultTab).clamp(0, 3),
    showUid: showUid ?? this.showUid,
    showIp: showIp ?? this.showIp,
    showStats: showStats ?? this.showStats,
    headerStyle: headerStyle ?? this.headerStyle,
    density: density ?? this.density,
  );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'defaultTab': defaultTab,
    'showUid': showUid,
    'showIp': showIp,
    'showStats': showStats,
    'headerStyle': headerStyle.name,
    'density': density.name,
  };

  factory ProfilePreferences.fromJson(Map<String, dynamic> json) {
    final rawTab = json['defaultTab'];
    final tab = rawTab is num
        ? rawTab.toInt()
        : int.tryParse(rawTab?.toString() ?? '') ?? 0;
    final styleName = json['headerStyle']?.toString() ?? '';
    final densityName = json['density']?.toString() ?? '';
    return ProfilePreferences(
      defaultTab: tab.clamp(0, 3),
      showUid: _bool(json['showUid'], fallback: true),
      showIp: _bool(json['showIp'], fallback: true),
      showStats: _bool(json['showStats'], fallback: true),
      headerStyle: ProfileHeaderStyle.values.firstWhere(
        (value) => value.name == styleName,
        orElse: () => ProfileHeaderStyle.theme,
      ),
      density: ProfileGridDensity.values.firstWhere(
        (value) => value.name == densityName,
        orElse: () => ProfileGridDensity.standard,
      ),
    );
  }
}

bool _bool(Object? value, {required bool fallback}) => switch (value) {
  bool v => v,
  num v => v != 0,
  String v => v == 'true' || v == '1',
  _ => fallback,
};
