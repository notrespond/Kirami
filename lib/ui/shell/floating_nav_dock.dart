import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/account_anchor_provider.dart';
import '../../providers/account_provider.dart';
import '../../providers/dynamic_providers.dart';
import '../../providers/update_provider.dart';
import '../widgets/account_popover.dart';
import '../widgets/morphing_avatar.dart';
import '../widgets/bili_nav_rail_item.dart';

class FloatingNavDock extends ConsumerWidget {
  const FloatingNavDock({
    super.key,
    required this.location,
    required this.onNavigate,
  });

  static final GlobalKey dockBoundaryKey = GlobalKey(debugLabel: 'nav-dock');

  final String location;
  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final railColor = isDark
        ? scheme.surfaceContainerLow.withValues(
            alpha: AppTheme.darkSurfaceGlowOpacity,
          )
        : scheme.surfaceContainer;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : scheme.outlineVariant;
    final account =
        ref.watch(accountProvider).asData?.value ??
        ref.read(accountProvider.notifier).lastAccount;
    final sideRailActive =
        ref.watch(accountAnchorProvider) == AccountAnchor.sideRail;
    final items = [
      (type: BiliNavType.home, path: '/', label: '首页'),
      (type: BiliNavType.dynamicFeed, path: '/dynamic', label: '动态'),
      (type: BiliNavType.live, path: '/live', label: '直播'),
      (type: BiliNavType.anime, path: '/anime', label: '看番'),
      (type: BiliNavType.history, path: '/history', label: '历史'),
      (type: BiliNavType.settings, path: '/settings', label: '设置'),
    ];
    final activeIndex = items.indexWhere(
      (item) =>
          location == item.path ||
          (item.path == '/live' && location.startsWith('/live/')) ||
          (item.path == '/anime' && location.startsWith('/anime')),
    );
    final hasUpdate = ref.watch(updateProvider).available;
    final dynamicUnread = ref.watch(dynamicUnreadProvider) > 0;
    return KeyedSubtree(
      key: dockBoundaryKey,
      child: Container(
        key: const Key('desktop-navigation'),
        width: 68,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Container(
            key: const Key('nav-rail-surface'),
            decoration: BoxDecoration(
              color: railColor,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 12, 0, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (var index = 0; index < items.length; index++)
                        Center(
                          child: NavRailPillItem(
                            type: items[index].type,
                            label: items[index].label,
                            isSelected: index == activeIndex,
                            showBadge:
                                items[index].type == BiliNavType.dynamicFeed &&
                                dynamicUnread,
                            showUpdateBadge:
                                items[index].type == BiliNavType.settings &&
                                hasUpdate,
                            width: 60,
                            onTap: () => onNavigate(items[index].path),
                          ),
                        ),
                      const Spacer(),
                      Center(
                        child: InkWell(
                          key: const Key('navigation-account'),
                          onTap: () async {
                            final value = account;
                            if (value == null) {
                              ref.read(accountAnchorProvider.notifier).clear();
                              onNavigate('/vip');
                              return;
                            }
                            final box = dockBoundaryKey.currentContext
                                ?.findRenderObject();
                            final anchorRect = box is RenderBox && box.hasSize
                                ? box.localToGlobal(Offset.zero) & box.size
                                : null;
                            ref
                                .read(accountAnchorProvider.notifier)
                                .select(AccountAnchor.sideRail);
                            await showAccountPopover(
                              context,
                              ref,
                              value,
                              anchorRect: anchorRect,
                            );
                            if (!context.mounted) return;
                            if (!isAccountLocation(
                              GoRouterState.of(context).uri.path,
                            )) {
                              ref.read(accountAnchorProvider.notifier).clear();
                            }
                          },
                          borderRadius: BorderRadius.circular(28),
                          child: SizedBox(
                            width: 56,
                            child: Column(
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    MorphingAvatar(
                                      account: account,
                                      active: sideRailActive,
                                    ),
                                    if (account?.vip.isActive == true)
                                      Positioned(
                                        right: -2,
                                        bottom: -2,
                                        child: Container(
                                          width: 16,
                                          height: 16,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: scheme.primary,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: scheme.surface,
                                              width: 2,
                                            ),
                                          ),
                                          child: Text(
                                            'V',
                                            style: TextStyle(
                                              fontSize: 8,
                                              color: scheme.onPrimary,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  '账号',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      key: const Key('nav-rail-divider'),
                      width: 1,
                      color: dividerColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
