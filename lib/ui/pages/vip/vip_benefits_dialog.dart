import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/content/vip_privilege_service.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/router/kirami_page_transitions.dart';
import '../../../core/widgets/pili_toast.dart';
import '../../../models/account.dart';
import '../../../models/vip_privilege.dart';
import '../../../providers/vip_provider.dart';
import '../../widgets/kirami_connected_segment.dart';
import '../../widgets/kirami_micro_loader.dart';

const Color _vipSakura = Color(0xFFFB7299);
const Color _vipAccentLight = Color(0xFFB54866);
const Color _vipAccentDark = Color(0xFFF2B8C6);

typedef VipCenterDialog = VipBenefitsDialog;

Future<void> showVipCenterDialog(
  BuildContext context,
  Account account, {
  @visibleForTesting VipPrivilegeService? serviceOverride,
  @visibleForTesting VoidCallback? onOpenCenter,
}) => showVipBenefitsDialog(
  context,
  account,
  serviceOverride: serviceOverride,
  onOpenCenter: onOpenCenter,
);

/// Opens the native M3E membership status & benefits dialog for the signed-in
/// account.
Future<void> showVipBenefitsDialog(
  BuildContext context,
  Account account, {
  @visibleForTesting VipPrivilegeService? serviceOverride,
  @visibleForTesting VoidCallback? onOpenCenter,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭大会员权益',
    barrierColor: Colors.black.withValues(alpha: 0.30),
    transitionDuration: KiramiDesktopFadeTransitionBuilder.enterDuration,
    pageBuilder: (dialogContext, animation, secondaryAnimation) => Center(
      child: VipBenefitsDialog(
        account: account,
        serviceOverride: serviceOverride,
        onOpenCenter: onOpenCenter,
      ),
    ),
    transitionBuilder: KiramiDesktopFadeTransitionBuilder.buildRouteTransitions,
  );
}

class VipBenefitsDialog extends ConsumerStatefulWidget {
  const VipBenefitsDialog({
    super.key,
    required this.account,
    this.serviceOverride,
    this.onOpenCenter,
  });

  final Account account;
  final VipPrivilegeService? serviceOverride;
  final VoidCallback? onOpenCenter;

  @override
  ConsumerState<VipBenefitsDialog> createState() => _VipBenefitsDialogState();
}

class _VipBenefitsDialogState extends ConsumerState<VipBenefitsDialog> {
  CancelToken? _cancelToken;
  VipPrivilegeSnapshot? _snapshot;
  String? _error;
  bool _loading = true;
  final Set<int> _claimingTypes = {};
  bool _disposed = false;

  VipInfo get _vip => widget.account.vip;

  @override
  void initState() {
    super.initState();
    if (_vip.isActive) {
      unawaited(_load());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelToken?.cancel('vip_dialog_dispose');
    super.dispose();
  }

  Future<VipPrivilegeService> _service() async {
    final override = widget.serviceOverride;
    if (override != null) return override;
    return ref.read(vipPrivilegeServiceProvider.future);
  }

  Future<void> _load() async {
    if (_disposed || !_vip.isActive) return;
    _cancelToken?.cancel('vip_dialog_reload');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final service = await _service();
      final snapshot = await service.status(cancelToken: token);
      if (!mounted || _disposed || token.isCancelled) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || _disposed || token.isCancelled) return;
      setState(() {
        _error = _errorText(error);
        _loading = false;
      });
    }
  }

  String _errorText(Object error) {
    if (error is BiliApiException) {
      return error.message.isEmpty ? '权益状态查询失败' : error.message;
    }
    if (error is StateError) {
      return error.message;
    }
    return '权益状态查询失败，请稍后重试';
  }

  Future<void> _claim(VipPrivilege entry) async {
    if (_claimingTypes.contains(entry.type) || _loading || _disposed) return;
    setState(() => _claimingTypes.add(entry.type));
    final token = _cancelToken ?? CancelToken();
    _cancelToken = token;
    try {
      await _claimPrivilege(entry.type, token);
      if (!mounted || _disposed) return;
      _markClaimed(entry.type);
      PiliToast.show(
        context,
        '已领取 ${entry.title}',
        icon: Icons.redeem_rounded,
      );
    } on BiliApiException catch (error) {
      if (!mounted || _disposed) return;
      if (error.code == 69801) {
        _markClaimed(entry.type);
      }
      final fallback = error.code == 69801
          ? '本月 ${entry.title}已领取'
          : '领取失败，请稍后重试';
      PiliToast.show(
        context,
        error.message.isEmpty ? fallback : error.message,
      );
    } catch (error) {
      if (!mounted || _disposed) return;
      PiliToast.show(
        context,
        error is StateError ? error.message : '领取失败，请稍后重试',
      );
    } finally {
      if (mounted && !_disposed) {
        setState(() => _claimingTypes.remove(entry.type));
      }
    }
  }

  Future<void> _claimPrivilege(int type, CancelToken token) async {
    final service = await _service();
    if (type == 1) {
      await service.receiveBcoin(cancelToken: token);
    } else {
      await service.receive(type, cancelToken: token);
    }
  }

  void _markClaimed(int type) {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    setState(() {
      _snapshot = VipPrivilegeSnapshot(
        isVip: snapshot.isVip,
        entries: [
          for (final item in snapshot.entries)
            item.type == type ? item.copyWith(state: 1) : item,
        ],
      );
    });
  }

  Future<void> _openCenter() async {
    final override = widget.onOpenCenter;
    if (override != null) {
      override();
      return;
    }
    try {
      await Process.start('cmd', [
        '/c',
        'start',
        '',
        ApiConstants.vipCenter,
      ], runInShell: true);
    } catch (_) {
      if (!mounted) return;
      PiliToast.show(context, '无法打开浏览器，请手动访问 B 站大会员中心');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final viewport = MediaQuery.sizeOf(context);
    final width = math.max(280.0, math.min(400.0, viewport.width - 48));
    final accent = _vip.isActive
        ? (dark ? _vipAccentDark : _vipAccentLight)
        : cs.onSurfaceVariant;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _headerCard(cs, accent),
        const SizedBox(height: 16),
        _benefitsSection(cs, accent),
        const SizedBox(height: 16),
        _actions(cs),
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const Key('vip-benefits-dialog'),
        width: width,
        constraints: BoxConstraints(maxHeight: viewport.height - 48),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(28),
        ),
        child: SingleChildScrollView(child: content),
      ),
    );
  }

  Widget _headerCard(ColorScheme cs, Color accent) {
    final vip = _vip;
    final now = DateTime.now();
    final remaining = vip.remainingDays(now);
    final expiry = vip.expiresAt == null
        ? (vip.isActive ? '到期时间暂不可用' : '开通大会员解锁桌面端高画质与周期福利')
        : vip.isActive
        ? '${_date(vip.expiresAt!)} 到期 · 剩余 ${remaining ?? 0} 天'
        : '上次到期：${_date(vip.expiresAt!)}';

    const desktopPerks = <String>[
      '4K 超清',
      '杜比视界/全景声',
      '高帧率',
      '彩色弹幕',
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Color.alphaBlend(
                    (vip.isActive ? _vipSakura : accent).withValues(
                      alpha: vip.isActive ? 0.16 : 0.08,
                    ),
                    cs.surfaceContainerHigh,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  vip.isActive
                      ? Icons.workspace_premium_rounded
                      : Icons.workspace_premium_outlined,
                  size: 21,
                  color: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vip.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      expiry,
                      maxLines: 2,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                        height: 1.35,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _DialogCloseButton(
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final label in desktopPerks)
                _PermissionMicroCapsule(
                  label: label,
                  unlocked: vip.isActive,
                  cs: cs,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _benefitsSection(ColorScheme cs, Color accent) {
    if (!_vip.isActive) {
      return Container(
        key: const Key('vip-inactive-card'),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '开通大会员后可享桌面端完整权益',
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '解锁 4K 超清、杜比视界/全景声、高帧率播放与彩色弹幕，年度大会员还可每月领取 5 B 币券等周期福利。',
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '本月大会员权益',
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 8),
        if (_loading)
          _skeletonList(cs)
        else if (_error != null)
          _errorCard(cs)
        else
          _privilegeList(cs, accent),
      ],
    );
  }

  Widget _skeletonList(ColorScheme cs) {
    Widget row(int index, int count) => Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: _connectedRadius(index, count),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 96,
                  height: 12,
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 152,
                  height: 10,
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 56,
            height: 28,
            decoration: BoxDecoration(
              color: cs.onSurface.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ],
      ),
    );

    return Column(
      key: const Key('vip-privilege-skeleton'),
      children: [
        row(0, 2),
        const SizedBox(height: 2),
        row(1, 2),
      ],
    );
  }

  Widget _errorCard(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: cs.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const Key('vip-bcoin-retry'),
            onPressed: _load,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('重试', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _privilegeList(ColorScheme cs, Color accent) {
    final entries = _sortedEntries(_snapshot?.entries ?? const []);
    if (entries.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '暂无本月可领取权益',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          _privilegeRow(
            cs: cs,
            accent: accent,
            entry: entries[i],
            radius: _connectedRadius(i, entries.length),
          ),
        ],
      ],
    );
  }

  List<VipPrivilege> _sortedEntries(List<VipPrivilege> raw) {
    final list = [...raw];
    list.sort((a, b) {
      if (a.isBcoin != b.isBcoin) return a.isBcoin ? -1 : 1;
      return a.type.compareTo(b.type);
    });
    return list;
  }

  BorderRadius _connectedRadius(int index, int count) {
    if (count <= 1) return BorderRadius.circular(16);
    final isFirst = index == 0;
    final isLast = index == count - 1;
    return BorderRadius.vertical(
      top: Radius.circular(isFirst ? 16 : 4),
      bottom: Radius.circular(isLast ? 16 : 4),
    );
  }

  Widget _privilegeRow({
    required ColorScheme cs,
    required Color accent,
    required VipPrivilege entry,
    required BorderRadius radius,
  }) {
    final expire = entry.expiresAt == null
        ? ''
        : '有效期至 ${_date(entry.expiresAt!)}';
    final String subtitle;
    if (entry.claimed) {
      subtitle = entry.nextReceiveDays > 0
          ? '本月已领取 · ${entry.nextReceiveDays} 天后可再领'
          : '本月已领取';
    } else if (entry.expired) {
      subtitle = expire.isEmpty ? '本期卡券已过期' : '已过期 · $expire';
    } else if (entry.claimable) {
      subtitle = expire.isEmpty ? entry.description : '待领取 · $expire';
    } else {
      subtitle = entry.description;
    }

    final claiming = _claimingTypes.contains(entry.type);
    final Widget trailing;
    if (entry.claimable) {
      final claimKey = entry.isBcoin
          ? const Key('vip-bcoin-claim')
          : Key('vip-claim-${entry.type}');
      trailing = SizedBox(
        height: 30,
        child: FilledButton(
          key: claimKey,
          onPressed: () {
            if (!claiming) unawaited(_claim(entry));
          },
          style: FilledButton.styleFrom(
            minimumSize: const Size(56, 30),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
            elevation: 0,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: claiming
              ? KiramiMicroLoader(size: 12, color: cs.onPrimary)
              : const Text(
                  '领取',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
        ),
      );
    } else if (entry.claimed) {
      trailing = Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          '已领取',
          style: TextStyle(
            color: cs.primary,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    } else {
      trailing = Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          entry.expired ? '已过期' : '暂不可领',
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: radius,
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                accent.withValues(alpha: 0.14),
                cs.surfaceContainerHigh,
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.redeem_rounded, size: 17, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 11,
                    height: 1.35,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }

  Widget _actions(ColorScheme cs) {
    const duration = Duration(milliseconds: 160);
    const curve = Curves.easeOutCubic;
    Radius inner(bool hover, bool pressed) =>
        Radius.circular(pressed ? 12 : (hover ? 8 : 4));
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          Expanded(
            child: KiramiConnectedSegment(
              buttonKey: const Key('vip-open-center'),
              duration: duration,
              curve: curve,
              radiusBuilder: (hover, pressed, active) => BorderRadius.only(
                topLeft: const Radius.circular(19),
                bottomLeft: const Radius.circular(19),
                topRight: inner(hover, pressed),
                bottomRight: inner(hover, pressed),
              ),
              colorBuilder: (hover, pressed, active) {
                final alpha = pressed ? 0.24 : (hover ? 0.20 : 0.14);
                return Color.alphaBlend(
                  cs.primary.withValues(alpha: alpha),
                  cs.surfaceContainer,
                );
              },
              childBuilder: (hover, pressed, active) => SizedBox(
                height: 38,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 15,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '前往官网大会员中心',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: cs.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              onTap: () => unawaited(_openCenter()),
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: KiramiConnectedSegment(
              buttonKey: const Key('vip-close'),
              duration: duration,
              curve: curve,
              radiusBuilder: (hover, pressed, active) => BorderRadius.only(
                topLeft: inner(hover, pressed),
                bottomLeft: inner(hover, pressed),
                topRight: const Radius.circular(19),
                bottomRight: const Radius.circular(19),
              ),
              colorBuilder: (hover, pressed, active) {
                if (pressed) {
                  return Color.alphaBlend(
                    cs.onSurface.withValues(alpha: 0.12),
                    cs.surfaceContainerHigh,
                  );
                }
                return hover
                    ? Color.alphaBlend(
                        cs.onSurface.withValues(alpha: 0.07),
                        cs.surfaceContainerHigh,
                      )
                    : cs.surfaceContainerHigh;
              },
              childBuilder: (hover, pressed, active) => SizedBox(
                height: 38,
                child: Center(
                  child: Text(
                    '关闭',
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: 0.85),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  static String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}

class _PermissionMicroCapsule extends StatelessWidget {
  const _PermissionMicroCapsule({
    required this.label,
    required this.unlocked,
    required this.cs,
  });

  final String label;
  final bool unlocked;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    final fg = unlocked ? cs.primary : cs.onSurfaceVariant;
    final bg = unlocked
        ? Color.alphaBlend(
            cs.primary.withValues(alpha: 0.12),
            cs.surfaceContainerHigh,
          )
        : Color.alphaBlend(
            cs.onSurface.withValues(alpha: 0.05),
            cs.surfaceContainerHigh,
          );
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            unlocked ? Icons.check_rounded : Icons.lock_outline_rounded,
            size: 11,
            color: fg,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w500,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _DialogCloseButton extends StatefulWidget {
  const _DialogCloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_DialogCloseButton> createState() => _DialogCloseButtonState();
}

class _DialogCloseButtonState extends State<_DialogCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: '关闭',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        width: 28,
        height: 28,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _hover
              ? Color.alphaBlend(
                  cs.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
                  cs.surfaceContainerHigh,
                )
              : Colors.transparent,
          shape: BoxShape.circle,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            customBorder: const CircleBorder(),
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashColor: cs.onSurface.withValues(alpha: 0.06),
            onHover: (value) {
              if (_hover != value) setState(() => _hover = value);
            },
            child: Icon(
              Icons.close_rounded,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
