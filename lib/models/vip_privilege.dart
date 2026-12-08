/// One entry of `GET /x/vip/privilege/my` `data.list`.
///
/// The endpoint is the source of truth for the monthly/annual coupon state;
/// the UI must not infer 「已领取」 from the membership type alone.
class VipPrivilege {
  const VipPrivilege({
    required this.type,
    required this.state,
    this.expiresAt,
    this.vipType = 0,
    this.nextReceiveDays = 0,
    this.periodEndAt,
  });

  final int type;
  final int state;
  final DateTime? expiresAt;
  final int vipType;
  final int nextReceiveDays;
  final DateTime? periodEndAt;

  /// 1 = B币券. Other types are kept for completeness/debugging.
  bool get isBcoin => type == 1;

  /// 0 待领取, 1 已领取, 2 已过期/未达成.
  bool get claimable => state == 0;
  bool get claimed => state == 1;
  bool get expired => state == 2;

  String get title => switch (type) {
    1 => '5 B 币券',
    2 => '会员购优惠券',
    3 => '漫画福利券',
    4 => '会员购包邮券',
    5 => '漫画商城优惠券',
    6 => '装扮体验卡',
    7 => '课堂优惠券',
    _ => '大会员权益券 #$type',
  };

  String get description => switch (type) {
    1 => '每月专属 B 币券，可用于充电或购买漫读券',
    2 => '会员购满减福利券',
    3 => '哔哩哔哩漫画专属阅读福利',
    4 => '会员购订单运费减免',
    5 => '哔哩哔哩漫画商城优惠福利',
    6 => '个人装扮限时体验卡',
    7 => '哔哩哔哩课堂专属优惠券',
    _ => '大会员周期专属福利',
  };

  VipPrivilege copyWith({int? state, int? nextReceiveDays}) => VipPrivilege(
    type: type,
    state: state ?? this.state,
    expiresAt: expiresAt,
    vipType: vipType,
    nextReceiveDays: nextReceiveDays ?? this.nextReceiveDays,
    periodEndAt: periodEndAt,
  );

  factory VipPrivilege.fromJson(Map<String, dynamic> json) {
    final expire = json['expire_time'];
    final periodEnd = json['period_end_unix'];
    return VipPrivilege(
      type: _int(json['type']),
      state: _int(json['state']),
      expiresAt: expire is num && expire > 0
          ? DateTime.fromMillisecondsSinceEpoch(expire.toInt() * 1000)
          : null,
      vipType: _int(json['vip_type']),
      nextReceiveDays: _int(json['next_receive_days']),
      periodEndAt: periodEnd is num && periodEnd > 0
          ? DateTime.fromMillisecondsSinceEpoch(periodEnd.toInt() * 1000)
          : null,
    );
  }
}

class VipPrivilegeSnapshot {
  const VipPrivilegeSnapshot({required this.isVip, required this.entries});

  final bool isVip;
  final List<VipPrivilege> entries;

  VipPrivilege? get bcoin {
    for (final entry in entries) {
      if (entry.isBcoin) return entry;
    }
    return null;
  }

  factory VipPrivilegeSnapshot.fromJson(Map<String, dynamic> json) {
    final raw = json['list'];
    return VipPrivilegeSnapshot(
      isVip: json['is_vip'] == true,
      entries: [
        if (raw is List)
          for (final item in raw)
            if (item is Map)
              VipPrivilege.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}

int _int(Object? value) => value is num ? value.toInt() : 0;
