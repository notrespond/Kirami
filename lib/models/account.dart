import '../core/content/content_text.dart';

class VipInfo {
  const VipInfo({
    required this.type,
    required this.status,
    this.expiresAt,
    this.labelText = '',
    this.labelTheme = '',
  });

  final int type;
  final int status;
  final DateTime? expiresAt;

  /// Raw `/x/web-interface/nav` `vip_label.text`, e.g. 「年度大会员」
  /// 「十年大会员」. Empty when the response did not provide a label.
  final String labelText;

  /// `vip_label.label_theme` (`vip` / `annual_vip` / `ten_annual_vip` ...).
  final String labelTheme;

  bool get isActive => status == 1;

  /// Annual-or-longer membership. `type == 2` covers annual, ten-year and
  /// hundred-year plans; the exact wording comes from [labelText].
  bool get isAnnual => isActive && type >= 2;

  String get label => isActive ? badgeLabel : '未开通大会员';

  /// Compact badge wording. Never says 「年度大会员」 for a monthly plan and
  /// never claims an active membership when the live nav says otherwise.
  String get badgeLabel {
    if (!isActive) return '未开通';
    final text = labelText.trim();
    if (text.isNotEmpty) return text;
    return switch (labelTheme) {
      'ten_annual_vip' => '十年大会员',
      'hundred_annual_vip' => '百年大会员',
      'annual_vip' => '年度大会员',
      'vip' => '大会员',
      _ => type >= 2 ? '年度大会员' : '大会员',
    };
  }

  /// Whole days until [expiresAt], rounded up, or null when inactive/unknown.
  int? remainingDays(DateTime now) {
    if (!isActive) return null;
    final due = expiresAt;
    if (due == null) return null;
    final milliseconds = due.difference(now).inMilliseconds;
    if (milliseconds <= 0) return 0;
    return (milliseconds / Duration.millisecondsPerDay).ceil();
  }

  factory VipInfo.fromJson(Map<String, dynamic> json) {
    final nested = json['vip'];
    final vip = nested is Map
        ? Map<String, dynamic>.from(nested)
        : json;
    final label = vip['label'];
    final labelMap = label is Map
        ? Map<String, dynamic>.from(label)
        : const <String, dynamic>{};
    final topLabel = json['vip_label'];
    final topLabelMap = topLabel is Map
        ? Map<String, dynamic>.from(topLabel)
        : const <String, dynamic>{};
    final due = vip['due_date'] ?? json['due_date'] ?? json['vipDueDate'];
    return VipInfo(
      type: _int(vip['type'] ?? vip['vipType'] ?? json['vipType']),
      status: _int(vip['status'] ?? vip['vipStatus'] ?? json['vipStatus']),
      expiresAt: due is num && due > 0
          ? DateTime.fromMillisecondsSinceEpoch(due.toInt())
          : null,
      labelText:
          (labelMap['text'] ??
                  topLabelMap['text'] ??
                  json['vip_label_text'] ??
                  '')
              .toString()
              .trim(),
      labelTheme:
          (labelMap['label_theme'] ??
                  topLabelMap['label_theme'] ??
                  json['vip_label_theme'] ??
                  '')
              .toString()
              .trim(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VipInfo &&
      other.type == type &&
      other.status == status &&
      other.expiresAt == expiresAt &&
      other.labelText == labelText &&
      other.labelTheme == labelTheme;

  @override
  int get hashCode =>
      Object.hash(type, status, expiresAt, labelText, labelTheme);
}

class Account {
  const Account({
    required this.mid,
    required this.name,
    required this.avatarUrl,
    required this.vip,
    this.coins = 0,
    this.level = 0,
    this.exp = 0,
    this.nextExp = 0,
    this.bcoin,
    this.sign = '',
    this.ipLocation,
    this.followers = 0,
    this.followingCount = 0,
    this.dynamicCount = 0,
    this.isSeniorMember = false,
  });
  final int mid;
  final String name;
  final String avatarUrl;
  final VipInfo vip;
  final int coins;
  final int level;
  final int exp;
  final int nextExp;
  final int? bcoin;
  final String sign;
  final String? ipLocation;
  final int followers;
  final int followingCount;
  final int dynamicCount;
  final bool isSeniorMember;

  Account copyWith({
    int? coins,
    int? level,
    int? exp,
    int? nextExp,
    int? bcoin,
    String? sign,
    String? ipLocation,
    int? followers,
    int? followingCount,
    int? dynamicCount,
    bool? isSeniorMember,
  }) => Account(
    mid: mid,
    name: name,
    avatarUrl: avatarUrl,
    vip: vip,
    coins: coins ?? this.coins,
    level: level ?? this.level,
    exp: exp ?? this.exp,
    nextExp: nextExp ?? this.nextExp,
    bcoin: bcoin ?? this.bcoin,
    sign: sign ?? this.sign,
    ipLocation: ipLocation ?? this.ipLocation,
    followers: followers ?? this.followers,
    followingCount: followingCount ?? this.followingCount,
    dynamicCount: dynamicCount ?? this.dynamicCount,
    isSeniorMember: isSeniorMember ?? this.isSeniorMember,
  );

  /// Fills identity gaps in a fresh `/nav` response with the last persisted
  /// profile, so the popover never regresses to zeroed stats after a restart.
  Account mergedWith(Account cached) {
    if (cached.mid != mid) return this;
    return Account(
      mid: mid,
      name: name.isNotEmpty ? name : cached.name,
      avatarUrl: avatarUrl.isNotEmpty ? avatarUrl : cached.avatarUrl,
      // A successful nav response is authoritative for the signed-in user,
      // including an expired/missing membership. Cached VIP data is only used
      // when the whole nav request fails and AccountController serves cache.
      vip: vip,
      coins: coins != 0 ? coins : cached.coins,
      level: level != 0 ? level : cached.level,
      exp: exp != 0 ? exp : cached.exp,
      nextExp: nextExp != 0 ? nextExp : cached.nextExp,
      bcoin: bcoin ?? cached.bcoin,
      sign: sign.isNotEmpty ? sign : cached.sign,
      ipLocation: ipLocation ?? cached.ipLocation,
      followers: followers != 0 ? followers : cached.followers,
      followingCount: followingCount != 0
          ? followingCount
          : cached.followingCount,
      dynamicCount: dynamicCount != 0 ? dynamicCount : cached.dynamicCount,
      isSeniorMember: isSeniorMember || cached.isSeniorMember,
    );
  }

  Map<String, dynamic> toJson() => {
    'mid': mid,
    'name': name,
    'face': avatarUrl,
    'coins': coins,
    'level': level,
    'exp': exp,
    'next_exp': nextExp,
    'bcoin': bcoin,
    'sign': sign,
    'ip_location': ipLocation,
    'followers': followers,
    'following': followingCount,
    'dynamic_count': dynamicCount,
    'is_senior_member': isSeniorMember,
    'vip_type': vip.type,
    'vip_status': vip.status,
    'vip_due': vip.expiresAt?.millisecondsSinceEpoch,
    'vip_label_text': vip.labelText,
    'vip_label_theme': vip.labelTheme,
  };

  factory Account.fromCache(Map<String, dynamic> json) {
    final due = json['vip_due'];
    return Account(
      mid: _int(json['mid']),
      name: json['name']?.toString() ?? '',
      avatarUrl: json['face']?.toString() ?? '',
      vip: VipInfo(
        type: _int(json['vip_type']),
        status: _int(json['vip_status']),
        expiresAt: due is num && due > 0
            ? DateTime.fromMillisecondsSinceEpoch(due.toInt())
            : null,
        labelText: json['vip_label_text']?.toString() ?? '',
        labelTheme: json['vip_label_theme']?.toString() ?? '',
      ),
      coins: _int(json['coins']),
      level: _int(json['level']),
      exp: _int(json['exp']),
      nextExp: _int(json['next_exp']),
      bcoin: json['bcoin'] is num ? (json['bcoin'] as num).toInt() : null,
      sign: json['sign']?.toString() ?? '',
      ipLocation: json['ip_location']?.toString(),
      followers: _int(json['followers']),
      followingCount: _int(json['following']),
      dynamicCount: _int(json['dynamic_count']),
      isSeniorMember: json['is_senior_member'] == true,
    );
  }

  static Account? fromNavigation(Map<String, dynamic> json) {
    if (json['isLogin'] == false) return null;
    if (json['isLogin'] != true ||
        json['mid'] is! num ||
        json['uname'] is! String) {
      throw const FormatException('用户信息响应不完整');
    }
    final levelInfo = _levelInfo(json);
    return Account(
      mid: (json['mid'] as num).toInt(),
      name: json['uname'] as String,
      avatarUrl: normalizeMediaUrl(json['face'] as String? ?? ''),
      vip: VipInfo.fromJson(
        json['vip'] is Map
            ? Map<String, dynamic>.from(json['vip'] as Map)
            : json,
      ),
      coins: json['money'] is num ? (json['money'] as num).toInt() : 0,
      level: levelInfo['current_level'] is num
          ? (levelInfo['current_level'] as num).toInt()
          : 0,
      exp: levelInfo['current_exp'] is num
          ? (levelInfo['current_exp'] as num).toInt()
          : 0,
      nextExp: levelInfo['next_exp'] is num
          ? (levelInfo['next_exp'] as num).toInt()
          : 0,
      bcoin:
          json['wallet'] is Map &&
              (json['wallet'] as Map)['bcoin_balance'] is num
          ? ((json['wallet'] as Map)['bcoin_balance'] as num).toInt()
          : null,
      sign: json['sign']?.toString() ?? '',
      ipLocation: json['ip_region']?.toString(),
      followers: json['follower'] is num
          ? (json['follower'] as num).toInt()
          : 0,
      followingCount: json['following'] is num
          ? (json['following'] as num).toInt()
          : 0,
      dynamicCount: json['dynamic_count'] is num
          ? (json['dynamic_count'] as num).toInt()
          : 0,
      isSeniorMember:
          json['is_senior_member'] == 1 || json['is_senior_member'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Account &&
      other.mid == mid &&
      other.name == name &&
      other.avatarUrl == avatarUrl &&
      other.vip == vip &&
      other.coins == coins &&
      other.level == level &&
      other.exp == exp &&
      other.nextExp == nextExp &&
      other.bcoin == bcoin &&
      other.sign == sign &&
      other.ipLocation == ipLocation &&
      other.followers == followers &&
      other.followingCount == followingCount &&
      other.dynamicCount == dynamicCount &&
      other.isSeniorMember == isSeniorMember;

  @override
  int get hashCode => Object.hash(
    mid,
    name,
    avatarUrl,
    vip,
    coins,
    level,
    exp,
    nextExp,
    bcoin,
    sign,
    ipLocation,
    followers,
    followingCount,
    dynamicCount,
    isSeniorMember,
  );
}

int _int(Object? value) => value is num ? value.toInt() : 0;

Map<String, dynamic> _levelInfo(Map<String, dynamic> json) {
  final value = json['level_info'];
  return value is Map
      ? Map<String, dynamic>.from(value)
      : const <String, dynamic>{};
}

class AccountStats {
  const AccountStats({
    required this.following,
    required this.followers,
    required this.dynamicCount,
  });

  final int following;
  final int followers;
  final int dynamicCount;

  factory AccountStats.fromJson(Map<String, dynamic> json) => AccountStats(
    following: _int(json['following'] ?? json['attention']),
    followers: _int(json['follower'] ?? json['fans']),
    dynamicCount: _int(json['dynamic_count'] ?? json['dynamic']),
  );
}

class LoginQr {
  const LoginQr({
    required this.url,
    required this.key,
    required this.expiresAt,
  });
  final String url;
  final String key;
  final DateTime expiresAt;

  factory LoginQr.fromJson(Map<String, dynamic> json, DateTime now) {
    final url = json['url'];
    final key = json['qrcode_key'];
    final uri = url is String ? Uri.tryParse(url) : null;
    if (key is! String ||
        key.isEmpty ||
        uri == null ||
        uri.scheme != 'https' ||
        !(uri.host == 'bilibili.com' || uri.host.endsWith('.bilibili.com'))) {
      throw const FormatException('二维码响应不完整');
    }
    return LoginQr(
      url: url as String,
      key: key,
      expiresAt: now.add(const Duration(seconds: 180)),
    );
  }
}

enum QrStatus {
  generating,
  waiting,
  scanned,
  expired,
  verifying,
  success,
  error,
}
