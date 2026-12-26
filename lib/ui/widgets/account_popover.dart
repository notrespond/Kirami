import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/content/content_text.dart';
import '../../core/router/kirami_page_transitions.dart';
import '../../models/account.dart';
import '../../models/saved_account.dart';
import '../../providers/account_provider.dart';
import '../../providers/profile_provider.dart';
import '../pages/vip/qr_login_dialog.dart';
import '../pages/vip/vip_benefits_dialog.dart';
import 'account_avatar.dart';
import 'account_switcher_list.dart';
import 'bili_level_badge.dart';
import 'bili_motion.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import 'transient_overlays.dart';

Future<void> showAccountPopover(
  BuildContext context,
  WidgetRef ref,
  Account account, {
  Rect? anchorRect,
}) async {
  final navRect = anchorRect ?? _resolveAnchorRect(context);
  VoidCallback? closer;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭账号资料卡',
      barrierColor: Colors.black.withValues(alpha: 0.18),
      transitionDuration: KiramiDesktopFadeTransitionBuilder.enterDuration,
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        closer ??= () {
          if (dialogContext.mounted) Navigator.of(dialogContext).maybePop();
        };
        TransientOverlays.register(closer!);
        final viewport = MediaQuery.sizeOf(dialogContext);
        const cardWidth = 376.0;
        final maxLeft = (viewport.width - cardWidth - 12).clamp(
          0.0,
          double.infinity,
        );
        final left = navRect == null
            ? 84.0
            : (navRect.right + 8).clamp(0.0, maxLeft);
        final bottom = navRect == null
            ? 86.0
            : (viewport.height - navRect.bottom).clamp(0.0, double.infinity);
        return Stack(
          children: [
            Positioned(
              left: left,
              bottom: bottom,
              child: KiramiDesktopFadeTransitionBuilder.buildFade(
                dialogContext,
                animation,
                _AccountPopover(account: account, originContext: context),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (
        dialogContext,
        animation,
        secondaryAnimation,
        child,
      ) => child,
    );
  } finally {
    final registered = closer;
    if (registered != null) TransientOverlays.unregister(registered);
  }
}

Rect? _resolveAnchorRect(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

class _AccountPopover extends ConsumerStatefulWidget {
  const _AccountPopover({required this.account, required this.originContext});

  final Account account;
  final BuildContext originContext;

  @override
  ConsumerState<_AccountPopover> createState() => _AccountPopoverState();
}

class _AccountPopoverState extends ConsumerState<_AccountPopover> {
  bool _hover = false;
  bool _switchingView = false;
  int? _switchingMid;

  Account get _account => widget.account;

  void _goProfile() {
    Navigator.of(context).pop();
    GoRouter.of(widget.originContext).go(
      Uri(
        path: '/profile',
        queryParameters: {
          'mid': '${_account.mid}',
          if (_account.name.isNotEmpty) 'name': _account.name,
          if (_account.avatarUrl.isNotEmpty) 'face': _account.avatarUrl,
        },
      ).toString(),
    );
  }

  void _openVipBenefits() {
    final origin = widget.originContext;
    Navigator.of(context).pop();
    if (!origin.mounted) return;
    unawaited(showVipBenefitsDialog(origin, _account));
  }

  void _switchAccount() {
    setState(() => _switchingView = true);
    unawaited(ref.read(savedAccountsProvider.notifier).reload());
  }

  Future<void> _addAccount() async {
    final origin = widget.originContext;
    await ref.read(accountProvider.notifier).snapshotCurrentAccount();
    if (!mounted) return;
    Navigator.of(context).pop();
    if (origin.mounted) {
      unawaited(showQrLogin(origin, isAddingAccount: true));
    }
  }

  Future<void> _selectSavedAccount(SavedAccountRecord record) async {
    if (record.mid == _account.mid) {
      setState(() => _switchingView = false);
      return;
    }
    if (record.sessionExpired || !record.hasSession) {
      await _addAccount();
      return;
    }
    setState(() => _switchingMid = record.mid);
    final result = await ref
        .read(accountProvider.notifier)
        .switchAccount(record.mid);
    if (!mounted) return;
    if (result.ok) {
      final origin = widget.originContext;
      Navigator.of(context).pop();
      if (origin.mounted && result.status == AccountSwitchStatus.switched) {
        PiliToast.show(
          origin,
          '已切换至「${result.account?.name ?? record.account.name}」',
        );
      }
      return;
    }
    setState(() => _switchingMid = null);
    PiliToast.show(context, result.message ?? '切换账号失败，请重试');
  }

  Future<void> _removeSavedAccount(SavedAccountRecord record) async {
    final confirmed = await confirmRemoveSavedAccount(context, record);
    if (!confirmed || !mounted) return;
    final removingActive = record.mid == _account.mid;
    await ref.read(accountProvider.notifier).removeSavedAccount(record.mid);
    if (!mounted) return;
    if (removingActive) {
      final origin = widget.originContext;
      Navigator.of(context).pop();
      if (origin.mounted) PiliToast.show(origin, '已移除账号记录');
    } else {
      PiliToast.show(context, '已移除「${record.account.name}」');
    }
  }

  Future<void> _signOut() async {
    try {
      await ref.read(accountProvider.notifier).signOut();
    } catch (error) {
      if (!widget.originContext.mounted) return;
      PiliToast.show(widget.originContext, '退出登录失败：$error');
    }
  }

  void _logout() {
    Navigator.of(context).pop();
    unawaited(_signOut());
  }

  void _openRelations({required bool fans}) {
    Navigator.of(context).pop();
    GoRouter.of(widget.originContext).go(
      Uri(
        path: '/profile/relations',
        queryParameters: {
          'mid': '${_account.mid}',
          'tab': fans ? 'fans' : 'following',
          'following': '${_account.followingCount}',
          'fans': '${_account.followers}',
          if (_account.name.isNotEmpty) 'name': _account.name,
        },
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(profileInfoProvider(_account.mid)).asData?.value;
    final cs = Theme.of(context).colorScheme;
    final level = info?.level ?? _account.level;
    final sign = info != null && info.sign.isNotEmpty
        ? info.sign
        : _account.sign;
    final follower = info?.follower ?? _account.followers;
    final following = info?.followingCount ?? _account.followingCount;
    final hasExp = _account.nextExp > 0;
    final maxed = level >= 6;
    final expValue = maxed
        ? 1.0
        : hasExp
        ? (_account.exp / _account.nextExp).clamp(0.0, 1.0)
        : 0.0;
    final expLabel = maxed
        ? 'EXP 已满级'
        : hasExp
        ? 'EXP ${_account.exp}/${_account.nextExp}'
        : '等级信息待同步';
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: 376,
          child: Container(
            key: const Key('account-popover'),
            padding: const EdgeInsets.all(20),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.06),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _switchingView
                  ? _buildSwitcherContent(cs)
                  : _buildProfileContent(
                      cs,
                      level: level,
                      sign: sign,
                      follower: follower,
                      following: following,
                      expValue: expValue,
                      expLabel: expLabel,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSwitcherContent(ColorScheme cs) {
    final saved = ref.watch(savedAccountsProvider).asData?.value ?? const [];
    final records = saved.isNotEmpty
        ? saved
        : [
            SavedAccountRecord(
              account: _account,
              lastUsedAtMs: 0,
              hasSession: true,
            ),
          ];
    return Column(
      key: const Key('account-popover-switcher'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Tooltip(
              message: '返回账号资料',
              child: InkWell(
                key: const Key('account-popover-switcher-back'),
                borderRadius: BorderRadius.circular(14),
                onTap: _switchingMid != null
                    ? null
                    : () => setState(() => _switchingView = false),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.arrow_back_rounded,
                    size: 18,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '切换账号',
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            _PopoverCloseButton(visible: true),
          ],
        ),
        const SizedBox(height: 12),
        AccountSwitcherList(
          records: records,
          activeMid: _account.mid,
          switchingMid: _switchingMid,
          compact: true,
          onSelect: (record) => unawaited(_selectSavedAccount(record)),
          onRemove: (record) => unawaited(_removeSavedAccount(record)),
          onAdd: () => unawaited(_addAccount()),
        ),
      ],
    );
  }

  Widget _buildProfileContent(
    ColorScheme cs, {
    required int level,
    required String sign,
    required int follower,
    required int following,
    required double expValue,
    required String expLabel,
  }) {
    return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _PopoverAvatar(account: _account),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _account.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (level > 0)
                                BiliLevelBadge(
                                  level: level,
                                  isSeniorMember: _account.isSeniorMember,
                                  height: 20,
                                  borderRadius: BorderRadius.circular(6),
                                  expressive: true,
                                ),
                              _VipPill(vip: _account.vip),
                            ],
                          ),
                          const SizedBox(height: 4),
                          _UidLine(
                            mid: _account.mid,
                            expiresAt: _account.vip.expiresAt,
                          ),
                          if (sign.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            SizedBox(
                              height: 18,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  sign,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: cs.onSurfaceVariant,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              _ExpProgress(value: expValue),
                              const SizedBox(width: 8),
                              Text(
                                expLabel,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant.withValues(
                                    alpha: 0.8,
                                  ),
                                  fontSize: 11.5,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _PopoverCloseButton(visible: _hover),
                  ],
                ),
                const SizedBox(height: 18),
                _ConnectedStatStrip(
                  coins: formatCount(_account.coins),
                  bcoin: _account.bcoin == null
                      ? '--'
                      : formatCount(_account.bcoin!),
                  following: formatCount(following),
                  follower: formatCount(follower),
                  onFollowing: () => _openRelations(fans: false),
                  onFollower: () => _openRelations(fans: true),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    _ConnectedActionButton(
                      buttonKey: const Key('account-popover-profile'),
                      icon: Icons.person_outline_rounded,
                      label: '主页',
                      tone: _PopoverActionTone.primary,
                      position: _PopoverGroupPosition.start,
                      onPressed: _goProfile,
                    ),
                    const SizedBox(width: 2),
                    _ConnectedActionButton(
                      buttonKey: const Key('account-popover-vip'),
                      icon: Icons.workspace_premium_outlined,
                      label: '大会员',
                      tone: _PopoverActionTone.tonal,
                      position: _PopoverGroupPosition.end,
                      onPressed: _openVipBenefits,
                    ),
                    const Spacer(),
                    _ConnectedActionButton(
                      buttonKey: const Key('account-popover-switch'),
                      icon: Icons.switch_account_outlined,
                      label: '切换',
                      tone: _PopoverActionTone.neutral,
                      position: _PopoverGroupPosition.start,
                      onPressed: _switchAccount,
                    ),
                    const SizedBox(width: 2),
                    _ConnectedActionButton(
                      buttonKey: const Key('account-popover-logout'),
                      icon: Icons.logout_rounded,
                      tooltip: '退出登录',
                      tone: _PopoverActionTone.danger,
                      position: _PopoverGroupPosition.end,
                      iconOnly: true,
                      onPressed: _logout,
                    ),
                  ],
                ),
              ],
            );
  }
}

class _PopoverAvatar extends StatelessWidget {
  const _PopoverAvatar({required this.account});

  final Account account;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const size = 54.0;
    const inner = size - 4;
    final innerRadius = inner * 0.32;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(innerRadius + 2),
                border: Border.all(
                  color: cs.primary.withValues(alpha: 0.45),
                  width: 1.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(innerRadius),
                child: AccountAvatar(
                  account: account,
                  size: inner,
                  clip: false,
                  borderRadius: BorderRadius.zero,
                ),
              ),
            ),
          ),
          if (account.vip.isActive)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 16,
                height: 16,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.surfaceContainer, width: 1.5),
                ),
                child: Text(
                  'V',
                  style: TextStyle(
                    color: cs.onPrimary,
                    fontSize: 8,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _UidLine extends StatefulWidget {
  const _UidLine({required this.mid, this.expiresAt});

  final int mid;
  final DateTime? expiresAt;

  @override
  State<_UidLine> createState() => _UidLineState();
}

class _UidLineState extends State<_UidLine> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: '${widget.mid}'));
    if (!mounted) return;
    _reset?.cancel();
    setState(() => _copied = true);
    _reset = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final expiresAt = widget.expiresAt;
    final expiry = expiresAt == null ? '' : ' · ${_date(expiresAt)} 到期';
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _copy,
        child: Text(
          _copied ? '已复制 UID' : 'UID: ${widget.mid}$expiry',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 10,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _ExpProgress extends StatelessWidget {
  const _ExpProgress({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 128,
      height: 4,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: value.clamp(0.0, 1.0),
          minHeight: 4,
          backgroundColor: cs.onSurface.withValues(alpha: 0.10),
          color: cs.primary,
        ),
      ),
    );
  }
}

class _PopoverCloseButton extends StatefulWidget {
  const _PopoverCloseButton({required this.visible});

  final bool visible;

  @override
  State<_PopoverCloseButton> createState() => _PopoverCloseButtonState();
}

class _PopoverCloseButtonState extends State<_PopoverCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: '关闭账号资料卡',
      child: AnimatedOpacity(
        opacity: widget.visible ? 1 : 0.35,
        duration: kMicroMotion,
        curve: kCurveM3,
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
                    cs.surfaceContainer,
                  )
                : Colors.transparent,
            shape: BoxShape.circle,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => Navigator.of(context).maybePop(),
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
                color: _hover ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _PopoverGroupPosition { start, middle, end }

class _ConnectedStatStrip extends StatelessWidget {
  const _ConnectedStatStrip({
    required this.coins,
    required this.bcoin,
    required this.following,
    required this.follower,
    required this.onFollowing,
    required this.onFollower,
  });

  final String coins;
  final String bcoin;
  final String following;
  final String follower;
  final VoidCallback onFollowing;
  final VoidCallback onFollower;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ConnectedStat(
            key: const Key('account-stat-coins'),
            value: coins,
            label: '硬币',
            icon: Icons.monetization_on_outlined,
            position: _PopoverGroupPosition.start,
          ),
        ),
        const SizedBox(width: 2),
        Expanded(
          child: _ConnectedStat(
            key: const Key('account-stat-bcoin'),
            value: bcoin,
            label: 'B币',
            icon: Icons.diamond_outlined,
            position: _PopoverGroupPosition.middle,
          ),
        ),
        const SizedBox(width: 2),
        Expanded(
          child: _ConnectedStat(
            key: const Key('account-stat-following'),
            value: following,
            label: '关注',
            icon: Icons.favorite_border_rounded,
            position: _PopoverGroupPosition.middle,
            onTap: onFollowing,
          ),
        ),
        const SizedBox(width: 2),
        Expanded(
          child: _ConnectedStat(
            key: const Key('account-stat-follower'),
            value: follower,
            label: '粉丝',
            icon: Icons.group_outlined,
            position: _PopoverGroupPosition.end,
            onTap: onFollower,
          ),
        ),
      ],
    );
  }
}

class _ConnectedStat extends StatefulWidget {
  const _ConnectedStat({
    super.key,
    required this.value,
    required this.label,
    required this.icon,
    required this.position,
    this.onTap,
  });

  final String value;
  final String label;
  final IconData icon;
  final _PopoverGroupPosition position;
  final VoidCallback? onTap;

  @override
  State<_ConnectedStat> createState() => _ConnectedStatState();
}

class _ConnectedStatState extends State<_ConnectedStat> {
  bool _hover = false;
  bool _pressed = false;
  bool get _interactive => widget.onTap != null;

  BorderRadius _radius() {
    const outer = Radius.circular(18);
    final inner = Radius.circular(
      _interactive && _pressed ? 12 : (_interactive && _hover ? 8 : 4),
    );
    return switch (widget.position) {
      _PopoverGroupPosition.start => BorderRadius.only(
        topLeft: outer,
        bottomLeft: outer,
        topRight: inner,
        bottomRight: inner,
      ),
      _PopoverGroupPosition.middle => BorderRadius.all(inner),
      _PopoverGroupPosition.end => BorderRadius.only(
        topLeft: inner,
        bottomLeft: inner,
        topRight: outer,
        bottomRight: outer,
      ),
    };
  }

  Widget _content(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            widget.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 13, color: cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = _radius();
    if (!_interactive) {
      // Static asset numbers must not react: no MouseRegion, no hand cursor,
      // no hover wash and no radius morph.
      return Container(
        height: 62,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: radius,
        ),
        child: _content(cs),
      );
    }
    final rest = cs.surfaceContainerHigh;
    final hoverColor = Color.alphaBlend(
      cs.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
      rest,
    );
    final pressedColor = Color.alphaBlend(
      cs.onSurface.withValues(alpha: dark ? 0.14 : 0.12),
      rest,
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: 62,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _pressed ? pressedColor : (_hover ? hoverColor : rest),
        borderRadius: radius,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) {
            if (_hover != value) setState(() => _hover = value);
          },
          onHighlightChanged: (value) {
            if (_pressed != value) setState(() => _pressed = value);
          },
          borderRadius: radius,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashColor: cs.onSurface.withValues(alpha: 0.06),
          child: AnimatedScale(
            scale: _pressed ? 0.97 : 1,
            duration: const Duration(milliseconds: 90),
            curve: kCurveSpring,
            child: _content(cs),
          ),
        ),
      ),
    );
  }
}

enum _PopoverActionTone { primary, tonal, neutral, danger }

class _ConnectedActionButton extends StatefulWidget {
  const _ConnectedActionButton({
    required this.buttonKey,
    required this.icon,
    required this.tone,
    required this.position,
    required this.onPressed,
    this.label,
    this.tooltip,
    this.iconOnly = false,
  });

  final Key buttonKey;
  final IconData icon;
  final _PopoverActionTone tone;
  final _PopoverGroupPosition position;
  final VoidCallback onPressed;
  final String? label;
  final String? tooltip;
  final bool iconOnly;

  @override
  State<_ConnectedActionButton> createState() => _ConnectedActionButtonState();
}

class _ConnectedActionButtonState extends State<_ConnectedActionButton> {
  bool _hover = false;
  bool _pressed = false;

  BorderRadius _radius() {
    const outer = Radius.circular(19);
    final inner = Radius.circular(_pressed ? 12 : (_hover ? 8 : 4));
    return switch (widget.position) {
      _PopoverGroupPosition.start => BorderRadius.only(
        topLeft: outer,
        bottomLeft: outer,
        topRight: inner,
        bottomRight: inner,
      ),
      _PopoverGroupPosition.middle => BorderRadius.all(inner),
      _PopoverGroupPosition.end => BorderRadius.only(
        topLeft: inner,
        bottomLeft: inner,
        topRight: outer,
        bottomRight: outer,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = cs.surfaceContainer;
    final neutral = cs.surfaceContainerHigh;
    final (
      restBg,
      hoverBg,
      pressedBg,
      restFg,
      activeFg,
    ) = switch (widget.tone) {
      _PopoverActionTone.primary => (
        cs.primary,
        Color.alphaBlend(cs.onPrimary.withValues(alpha: 0.08), cs.primary),
        Color.alphaBlend(cs.onPrimary.withValues(alpha: 0.14), cs.primary),
        cs.onPrimary,
        cs.onPrimary,
      ),
      _PopoverActionTone.tonal => (
        Color.alphaBlend(cs.primary.withValues(alpha: 0.12), surface),
        Color.alphaBlend(cs.primary.withValues(alpha: 0.20), surface),
        Color.alphaBlend(cs.primary.withValues(alpha: 0.24), surface),
        cs.primary,
        cs.primary,
      ),
      _PopoverActionTone.neutral => (
        neutral,
        Color.alphaBlend(
          cs.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
          neutral,
        ),
        Color.alphaBlend(
          cs.onSurface.withValues(alpha: dark ? 0.14 : 0.12),
          neutral,
        ),
        cs.onSurface.withValues(alpha: 0.85),
        cs.onSurface,
      ),
      _PopoverActionTone.danger => (
        neutral,
        Color.alphaBlend(cs.error.withValues(alpha: 0.14), neutral),
        Color.alphaBlend(cs.error.withValues(alpha: 0.20), neutral),
        cs.onSurfaceVariant,
        cs.error,
      ),
    };
    final radius = _radius();
    final background = _pressed
        ? pressedBg
        : (_hover ? hoverBg : restBg);
    final foreground = _hover || _pressed ? activeFg : restFg;
    final content = widget.iconOnly
        ? SizedBox(
            width: 38,
            height: 38,
            child: Center(
              child: Icon(widget.icon, size: 17, color: foreground),
            ),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 15, color: foreground),
                if (widget.label != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    widget.label!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: foreground,
                    ),
                  ),
                ],
              ],
            ),
          );
    Widget button = AnimatedContainer(
      key: widget.buttonKey,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: 38,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: background, borderRadius: radius),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onPressed,
          onHover: (value) {
            if (_hover != value) setState(() => _hover = value);
          },
          onHighlightChanged: (value) {
            if (_pressed != value) setState(() => _pressed = value);
          },
          borderRadius: radius,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashColor: widget.tone == _PopoverActionTone.primary
              ? cs.onPrimary.withValues(alpha: 0.12)
              : cs.onSurface.withValues(alpha: 0.06),
          child: AnimatedScale(
            scale: _pressed ? 0.97 : 1,
            duration: const Duration(milliseconds: 90),
            curve: kCurveSpring,
            child: content,
          ),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip != null) {
      button = Tooltip(message: tooltip, child: button);
    }
    return button;
  }
}

class _VipPill extends StatelessWidget {
  const _VipPill({required this.vip});

  final VipInfo vip;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = vip.isActive;
    final accent = active
        ? (dark ? const Color(0xFFF2B8C6) : const Color(0xFFB54866))
        : cs.onSurfaceVariant;
    final background = active
        ? Color.alphaBlend(
            const Color(0xFFFB7299).withValues(alpha: dark ? 0.16 : 0.12),
            cs.surfaceContainer,
          )
        : Color.alphaBlend(
            cs.onSurfaceVariant.withValues(alpha: 0.08),
            cs.surfaceContainer,
          );
    return Container(
      key: const Key('account-vip-pill'),
      height: 20,
      padding: EdgeInsets.only(left: active ? 5 : 7, right: 7),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
        border: active
            ? Border.all(color: accent.withValues(alpha: 0.22), width: 1)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (active) ...[
            _VipCrown(color: accent),
            const SizedBox(width: 3),
          ],
          Text(
            vip.badgeLabel,
            style: TextStyle(
              color: accent,
              fontSize: 10.5,
              height: 1,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _VipCrown extends StatelessWidget {
  const _VipCrown({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(11, 9),
      painter: _VipCrownPainter(color: color),
    );
  }
}

class _VipCrownPainter extends CustomPainter {
  const _VipCrownPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final path = Path()
      ..moveTo(size.width * 0.04, size.height * 0.82)
      ..lineTo(size.width * 0.12, size.height * 0.18)
      ..lineTo(size.width * 0.34, size.height * 0.5)
      ..lineTo(size.width * 0.5, size.height * 0.08)
      ..lineTo(size.width * 0.66, size.height * 0.5)
      ..lineTo(size.width * 0.88, size.height * 0.18)
      ..lineTo(size.width * 0.96, size.height * 0.82)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawRect(
      Rect.fromLTWH(
        size.width * 0.04,
        size.height * 0.82,
        size.width * 0.92,
        size.height * 0.14,
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _VipCrownPainter oldDelegate) =>
      oldDelegate.color != color;
}

String _date(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
