import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_toast.dart';
import '../../../models/profile_info.dart';
import '../../../models/profile_preferences.dart';
import '../../../models/profile_privacy.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../providers/profile_preferences_provider.dart';
import '../../widgets/bili_switch.dart';
import '../../widgets/bili_text_field.dart';
import '../../widgets/favorite_folder_dialogs.dart';
import '../../widgets/m3e_controls.dart';

Future<void> showProfilePreferencesSheet(
  BuildContext context, {
  required ProfileInfo info,
  required String initialSign,
  required ValueChanged<String> onSignatureSaved,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.46),
  builder: (_) => _ProfilePreferencesSheet(
    info: info,
    initialSign: initialSign,
    onSignatureSaved: onSignatureSaved,
  ),
);

class _ProfilePreferencesSheet extends ConsumerStatefulWidget {
  const _ProfilePreferencesSheet({
    required this.info,
    required this.initialSign,
    required this.onSignatureSaved,
  });

  final ProfileInfo info;
  final String initialSign;
  final ValueChanged<String> onSignatureSaved;

  @override
  ConsumerState<_ProfilePreferencesSheet> createState() =>
      _ProfilePreferencesSheetState();
}

class _ProfilePreferencesSheetState
    extends ConsumerState<_ProfilePreferencesSheet> {
  late final TextEditingController _sign = TextEditingController(
    text: widget.initialSign,
  );
  late String _savedSignSnapshot = widget.initialSign.trim();
  final _cancel = CancelToken();
  ProfilePrivacySettings? _privacy;
  bool _privacyLoading = true;
  String? _privacyError;
  bool? _historyShadow;
  bool _historyLoading = true;
  String? _historyError;
  bool _savingSign = false;
  bool _updatingHistory = false;
  final _updatingPrivacy = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadServer());
  }

  @override
  void dispose() {
    _cancel.cancel();
    _sign.dispose();
    super.dispose();
  }

  Future<void> _loadServer() async {
    setState(() {
      _historyLoading = true;
      _historyError = null;
    });
    // Privacy values come from the session-scoped provider. A cached snapshot
    // fills the switches immediately (no all-off flash); a fresh fetch only
    // runs when no snapshot exists yet.
    final cached = ref.read(profilePrivacyProvider).asData?.value;
    if (cached != null) {
      setState(() {
        _privacy = cached;
        _privacyLoading = false;
        _privacyError = null;
      });
    } else {
      setState(() {
        _privacyLoading = true;
        _privacyError = null;
      });
    }
    try {
      final privacy = await ref.read(profilePrivacyProvider.future);
      if (!mounted) return;
      setState(() {
        _privacy = privacy;
        _privacyLoading = false;
        _privacyError = null;
      });
    } catch (error) {
      if (!mounted) return;
      if (cached != null) {
        // Keep showing the cached snapshot; only surface the refresh failure.
        setState(() => _privacyError = null);
        return;
      }
      setState(() {
        _privacyLoading = false;
        _privacyError = favoriteErrorMessage(error);
      });
    }
    try {
      final service = await ref.read(profileSettingsServiceProvider.future);
      final shadow = await service.historyShadow(cancelToken: _cancel);
      if (!mounted) return;
      setState(() {
        _historyShadow = shadow;
        _historyLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _historyLoading = false;
        _historyError = favoriteErrorMessage(error);
      });
    }
  }

  Future<void> _saveSign() async {
    if (_savingSign) return;
    final text = _sign.text.trim();
    if (text.characters.length > 70) {
      PiliToast.show(context, '个性签名最多 70 字', icon: Icons.error_outline_rounded);
      return;
    }
    setState(() => _savingSign = true);
    try {
      final service = await ref.read(profileSettingsServiceProvider.future);
      await service.updateSignature(text);
      if (!mounted) return;
      _savedSignSnapshot = text;
      widget.onSignatureSaved(text);
      PiliToast.show(
        context,
        '个性签名已更新',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _savingSign = false);
    }
  }

  Future<void> _togglePrivacy(ProfilePrivacyField field, bool value) async {
    final current = _privacy;
    if (current == null || _updatingPrivacy.contains(field.field)) return;
    setState(() {
      _privacy = current.copyWithField(field.field, value);
      _updatingPrivacy.add(field.field);
    });
    try {
      final service = await ref.read(profileSettingsServiceProvider.future);
      await service.updatePrivacy(field: field, value: value);
      // Publish the accepted value so reopening the dialog within this
      // session shows the persisted state instead of the stale snapshot.
      ref.invalidate(profilePrivacyProvider);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        final latest = _privacy ?? current;
        _privacy = latest.copyWithField(field.field, current.valueOf(field));
      });
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _updatingPrivacy.remove(field.field));
    }
  }

  Future<void> _toggleHistory(bool value) async {
    if (_updatingHistory || _historyLoading) return;
    final previous = _historyShadow ?? false;
    setState(() {
      _historyShadow = value;
      _updatingHistory = true;
    });
    try {
      final service = await ref.read(profileSettingsServiceProvider.future);
      await service.setHistoryShadow(value);
      if (!mounted) return;
      ref.invalidate(historyShadowProvider);
      PiliToast.show(
        context,
        value ? '已暂停记录 B 站观看历史' : '已恢复记录 B 站观看历史',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _historyShadow = previous);
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _updatingHistory = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final prefs = ref.watch(profilePreferencesProvider);
    final account = ref.watch(accountProvider).asData?.value;
    final loggedIn = account != null;
    final signChanged = _sign.text.trim() != _savedSignSnapshot;
    final canSaveSign = loggedIn && !_savingSign && signChanged;
    ref.listen(settingsSaveErrorProvider, (previous, next) {
      if (next != null && next != previous && mounted) {
        PiliToast.show(context, next, icon: Icons.error_outline_rounded);
      }
    });
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        key: const Key('profile-preferences-sheet'),
        width: 560,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.84,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.36 : 0.14),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.tune_rounded,
                        size: 17,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '个人主页偏好',
                            style: TextStyle(
                              color: cs.onSurface,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '仅影响你的个人空间，不改变全局播放设置',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    M3eDialogCloseButton(
                      key: const Key('profile-prefs-close-btn'),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _SheetSectionTitle('个性签名'),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          children: [
                            BiliTextField(
                              controller: _sign,
                              hintText: '写点什么介绍自己',
                              height: 38,
                              fillColor: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(14),
                              focusedBorderRadius: BorderRadius.circular(12),
                              borderColor: Colors.transparent,
                              hoverBorderColor: Colors.transparent,
                              focusedBorderColor: cs.primary,
                              focusedBorderWidth: 1.5,
                              fieldKey: const Key('profile-sign-field'),
                              onChanged: (value) {
                                final chars = value.characters;
                                if (chars.length > 70) {
                                  final text = chars.take(70).toString();
                                  _sign.value = TextEditingValue(
                                    text: text,
                                    selection: TextSelection.collapsed(
                                      offset: text.length,
                                    ),
                                  );
                                }
                                setState(() {});
                              },
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                const Spacer(),
                                Text(
                                  '${_sign.text.characters.length}/70',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                _CompactPillButton(
                                  key: const Key('profile-sign-save'),
                                  label: _savingSign ? '保存中…' : '保存',
                                  enabled: canSaveSign,
                                  onTap: _saveSign,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      const _SheetSectionTitle('外观与默认布局'),
                      const SizedBox(height: 8),
                      _M3eGroupedCardRow(
                        radius: m3eGroupedRadius(0, 3),
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '默认打开标签页',
                              style: TextStyle(
                                color: cs.onSurface,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 10),
                            M3eSegmentedControl<int>(
                              values: const [0, 1, 2, 3],
                              selected: prefs.defaultTab,
                              expand: true,
                              label: (value) => profileDefaultTabLabels[value],
                              onSelected: (value) => ref
                                  .read(profilePreferencesProvider.notifier)
                                  .setDefaultTab(value),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 2),
                      _M3eGroupedCardRow(
                        radius: m3eGroupedRadius(1, 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '头图氛围',
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            M3eSegmentedControl<ProfileHeaderStyle>(
                              values: ProfileHeaderStyle.values,
                              selected: prefs.headerStyle,
                              label: (value) => value.label,
                              onSelected: (value) => ref
                                  .read(profilePreferencesProvider.notifier)
                                  .setHeaderStyle(value),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 2),
                      _M3eGroupedCardRow(
                        radius: m3eGroupedRadius(2, 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '网格密度',
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            M3eSegmentedControl<ProfileGridDensity>(
                              values: ProfileGridDensity.values,
                              selected: prefs.density,
                              label: (value) => value.label,
                              onSelected: (value) => ref
                                  .read(profilePreferencesProvider.notifier)
                                  .setDensity(value),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const _SheetSectionTitle('头部信息显示'),
                      const SizedBox(height: 8),
                      _M3eGroupedCardRow(
                        radius: m3eGroupedRadius(0, 3),
                        child: _SwitchRow(
                          key: const Key('profile-pref-uid'),
                          title: '显示 UID 标签',
                          subtitle: '头图区域的 UID 胶囊',
                          value: prefs.showUid,
                          onChanged: (value) => ref
                              .read(profilePreferencesProvider.notifier)
                              .setShowUid(value),
                        ),
                      ),
                      const SizedBox(height: 2),
                      _M3eGroupedCardRow(
                        radius: m3eGroupedRadius(1, 3),
                        child: _SwitchRow(
                          key: const Key('profile-pref-ip'),
                          title: '显示 IP 属地标签',
                          subtitle: '头图区域的 IP 属地胶囊',
                          value: prefs.showIp,
                          onChanged: (value) => ref
                              .read(profilePreferencesProvider.notifier)
                              .setShowIp(value),
                        ),
                      ),
                      const SizedBox(height: 2),
                      _M3eGroupedCardRow(
                        radius: m3eGroupedRadius(2, 3),
                        child: _SwitchRow(
                          key: const Key('profile-pref-stats'),
                          title: '显示硬币 / B币 / 关注 / 粉丝',
                          subtitle: '关闭后隐藏头部数据栏与关系入口',
                          value: prefs.showStats,
                          onChanged: (value) => ref
                              .read(profilePreferencesProvider.notifier)
                              .setShowStats(value),
                        ),
                      ),
                      const SizedBox(height: 18),
                      _SheetSectionTitle(
                        'B 站空间隐私',
                        trailing: _privacyLoading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: PiliLoader.micro(),
                              )
                            : null,
                      ),
                      const SizedBox(height: 8),
                      if (!loggedIn)
                        _M3eGroupedCardRow(
                          radius: m3eGroupedRadius(0, 1),
                          child: const _HintText('登录后可修改 B 站空间隐私'),
                        )
                      else if (_privacyError != null && _privacy == null)
                        _M3eGroupedCardRow(
                          radius: m3eGroupedRadius(0, 1),
                          child: _ServerError(
                            message: _privacyError ?? '隐私设置加载失败',
                            onRetry: _loadServer,
                          ),
                        )
                      else
                        for (
                          var i = 0;
                          i < ProfilePrivacyField.values.length;
                          i++
                        ) ...[
                          if (i > 0) const SizedBox(height: 2),
                          _M3eGroupedCardRow(
                            radius: m3eGroupedRadius(
                              i,
                              ProfilePrivacyField.values.length,
                            ),
                            child: _SwitchRow(
                              key: Key(
                                'profile-privacy-${ProfilePrivacyField.values[i].field}',
                              ),
                              title: ProfilePrivacyField.values[i].label,
                              subtitle: null,
                              // Before the first load completes the switches
                              // render dimmed and non-interactive instead of
                              // flashing a fake all-off state. The cached
                              // value (or false on the very first open) only
                              // fills the row so its height stays stable.
                              value:
                                  _privacy?.valueOf(
                                    ProfilePrivacyField.values[i],
                                  ) ??
                                  false,
                              busy: _privacyLoading ||
                                  _updatingPrivacy.contains(
                                    ProfilePrivacyField.values[i].field,
                                  ),
                              enabled: !_privacyLoading,
                              onChanged: (value) => _togglePrivacy(
                                ProfilePrivacyField.values[i],
                                value,
                              ),
                            ),
                          ),
                        ],
                      const SizedBox(height: 16),
                      _SheetSectionTitle(
                        '观看历史',
                        trailing: _historyLoading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: PiliLoader.micro(),
                              )
                            : null,
                      ),
                      const SizedBox(height: 8),
                      if (!loggedIn)
                        _M3eGroupedCardRow(
                          radius: m3eGroupedRadius(0, 1),
                          child: const _HintText('登录后可修改 B 站观看历史设置'),
                        )
                      else if (_historyError != null && _historyShadow == null)
                        _M3eGroupedCardRow(
                          radius: m3eGroupedRadius(0, 1),
                          child: _ServerError(
                            message: _historyError ?? '观看历史设置加载失败',
                            onRetry: _loadServer,
                          ),
                        )
                      else
                        _M3eGroupedCardRow(
                          radius: m3eGroupedRadius(0, 1),
                          child: _SwitchRow(
                            key: const Key('profile-history-shadow'),
                            title: '暂停记录观看历史',
                            subtitle: '开启后 B 站不再记录新的观看历史',
                            value: _historyShadow ?? false,
                            busy: _historyLoading || _updatingHistory,
                            enabled: !_historyLoading,
                            onChanged: _toggleHistory,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetSectionTitle extends StatelessWidget {
  const _SheetSectionTitle(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Row(
      children: [
        Text(
          text,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 6), trailing!],
      ],
    ),
  );
}

class _M3eGroupedCardRow extends StatelessWidget {
  const _M3eGroupedCardRow({
    required this.radius,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });

  final BorderRadius radius;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: radius),
      child: child,
    );
  }
}

class _CompactPillButton extends StatefulWidget {
  const _CompactPillButton({
    super.key,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_CompactPillButton> createState() => _CompactPillButtonState();
}

class _CompactPillButtonState extends State<_CompactPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = !widget.enabled
        ? cs.surfaceContainerHigh
        : _hovered
        ? Color.lerp(cs.primaryContainer, cs.primary, 0.12)!
        : cs.primaryContainer;
    final fg = widget.enabled
        ? cs.onPrimaryContainer
        : cs.onSurfaceVariant.withValues(alpha: 0.45);
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(
              widget.enabled && _hovered ? 10 : 16,
            ),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.busy = false,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool busy;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: enabled
                      ? cs.onSurface
                      : cs.onSurface.withValues(alpha: 0.45),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        // The switch must stay mounted during a pending request: unmounting it
        // into a spinner visually "turns off" the control. Busy state only
        // blocks input so repeated taps cannot start concurrent writes.
        IgnorePointer(
          ignoring: busy || !enabled,
          child: BiliSwitch(
            value: value,
            onChanged: onChanged,
            semanticLabel: title,
          ),
        ),
      ],
    );
  }
}

class _HintText extends StatelessWidget {
  const _HintText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: 10.5,
    ),
  );
}

class _ServerError extends StatelessWidget {
  const _ServerError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: TextStyle(color: cs.error, fontSize: 10.5),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('重试')),
      ],
    );
  }
}
