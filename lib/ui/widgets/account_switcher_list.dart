import 'package:flutter/material.dart';

import '../../core/widgets/pili_loader.dart';
import '../../models/saved_account.dart';
import 'account_avatar.dart';

/// Confirmation dialog shown before permanently deleting a recorded account's
/// local DPAPI-encrypted session blob and index entry.
Future<bool> confirmRemoveSavedAccount(
  BuildContext context,
  SavedAccountRecord record,
) async {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final cs = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (dialogContext) => AlertDialog(
      backgroundColor: dark ? cs.surfaceContainerHigh : cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: dark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.08),
        ),
      ),
      title: Text(
        '移除账号「${record.account.name}」？',
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      content: Text(
        '将删除此账号在本机加密保存的登录凭证与记录；不会影响 B 站服务端账号。',
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
      actions: [
        TextButton(
          key: const Key('saved-account-remove-cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          key: const Key('saved-account-remove-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(foregroundColor: cs.error),
          child: const Text('移除'),
        ),
      ],
    ),
  );
  return result == true;
}

/// Shared matte saved-account list used by both the left-rail account popover
/// and the `/vip` account page.
class AccountSwitcherList extends StatelessWidget {
  const AccountSwitcherList({
    super.key,
    required this.records,
    required this.activeMid,
    required this.onSelect,
    required this.onRemove,
    required this.onAdd,
    this.switchingMid,
    this.compact = false,
    this.showAddButton = true,
  });

  final List<SavedAccountRecord> records;
  final int? activeMid;
  final int? switchingMid;
  final ValueChanged<SavedAccountRecord> onSelect;
  final ValueChanged<SavedAccountRecord> onRemove;
  final VoidCallback onAdd;
  final bool compact;
  final bool showAddButton;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (records.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
            child: Text(
              '暂无已记录账号',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          )
        else
          for (var i = 0; i < records.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            _SavedAccountRow(
              key: Key('saved-account-${records[i].mid}'),
              record: records[i],
              active: activeMid != null && records[i].mid == activeMid,
              switching: switchingMid == records[i].mid,
              disabled: switchingMid != null && switchingMid != records[i].mid,
              compact: compact,
              onTap: () => onSelect(records[i]),
              onRemove: () => onRemove(records[i]),
            ),
          ],
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 224),
            child: SingleChildScrollView(child: list),
          )
        else
          list,
        if (showAddButton) ...[
          const SizedBox(height: 8),
          _AddAccountButton(
            onPressed: switchingMid == null ? onAdd : null,
            compact: compact,
          ),
        ],
      ],
    );
  }
}

class _SavedAccountRow extends StatefulWidget {
  const _SavedAccountRow({
    super.key,
    required this.record,
    required this.active,
    required this.switching,
    required this.disabled,
    required this.compact,
    required this.onTap,
    required this.onRemove,
  });

  final SavedAccountRecord record;
  final bool active;
  final bool switching;
  final bool disabled;
  final bool compact;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  State<_SavedAccountRow> createState() => _SavedAccountRowState();
}

class _SavedAccountRowState extends State<_SavedAccountRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final expired = widget.record.sessionExpired || !widget.record.hasSession;
    final baseBg = widget.active
        ? cs.primary.withValues(alpha: dark ? 0.14 : 0.10)
        : (dark
              ? Colors.white.withValues(alpha: 0.03)
              : cs.surfaceContainerHigh.withValues(alpha: 0.45));
    final hoverBg = widget.active
        ? cs.primary.withValues(alpha: dark ? 0.20 : 0.14)
        : (dark
              ? Colors.white.withValues(alpha: 0.07)
              : cs.surfaceContainerHigh);
    final borderColor = widget.active
        ? cs.primary.withValues(alpha: 0.34)
        : (dark
              ? Colors.white.withValues(alpha: _hover ? 0.10 : 0.05)
              : Colors.black.withValues(alpha: _hover ? 0.10 : 0.06));
    final vipLabel = widget.record.account.vip.isActive
        ? widget.record.account.vip.badgeLabel
        : null;

    return MouseRegion(
      cursor: widget.disabled
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Opacity(
        opacity: widget.disabled ? 0.55 : 1,
        child: Container(
          decoration: BoxDecoration(
            color: _hover && !widget.disabled ? hoverBg : baseBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              hoverColor: Colors.transparent,
              splashColor: cs.onSurface.withValues(alpha: 0.05),
              highlightColor: Colors.transparent,
              onTap: widget.disabled || widget.switching ? null : widget.onTap,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: widget.compact ? 8 : 10,
                ),
                child: Row(
                  children: [
                    AccountAvatar(
                      account: widget.record.account,
                      size: widget.compact ? 32 : 36,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  widget.record.account.name.isNotEmpty
                                      ? widget.record.account.name
                                      : 'UID ${widget.record.mid}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: cs.onSurface,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (widget.active) ...[
                                const SizedBox(width: 6),
                                _StatusPill(
                                  label: '当前',
                                  color: cs.primary,
                                  dark: dark,
                                ),
                              ] else if (expired) ...[
                                const SizedBox(width: 6),
                                _StatusPill(
                                  label: '已过期',
                                  color: cs.error,
                                  dark: dark,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            vipLabel == null
                                ? 'UID ${widget.record.mid}'
                                : 'UID ${widget.record.mid} · $vipLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 11,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (widget.switching)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: PiliLoader.micro(),
                        ),
                      )
                    else ...[
                      if (widget.active)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: cs.primary,
                          ),
                        ),
                      Tooltip(
                        message: '移除账号记录',
                        child: InkWell(
                          key: Key('saved-account-remove-${widget.record.mid}'),
                          borderRadius: BorderRadius.circular(8),
                          onTap: widget.disabled ? null : widget.onRemove,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 15,
                              color: cs.onSurfaceVariant.withValues(
                                alpha: _hover ? 0.95 : 0.55,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
    required this.dark,
  });

  final String label;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: color.withValues(alpha: dark ? 0.28 : 0.22),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: color,
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _AddAccountButton extends StatefulWidget {
  const _AddAccountButton({required this.onPressed, required this.compact});

  final VoidCallback? onPressed;
  final bool compact;

  @override
  State<_AddAccountButton> createState() => _AddAccountButtonState();
}

class _AddAccountButtonState extends State<_AddAccountButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onPressed != null;
    final bg = _hover && enabled
        ? cs.primary.withValues(alpha: dark ? 0.16 : 0.12)
        : (dark
              ? Colors.white.withValues(alpha: 0.04)
              : cs.surfaceContainerHigh.withValues(alpha: 0.65));
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _hover && enabled
                ? cs.primary.withValues(alpha: 0.34)
                : (dark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.08)),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const Key('saved-account-add'),
            borderRadius: BorderRadius.circular(10),
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: widget.onPressed,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: widget.compact ? 8 : 9,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.person_add_alt_1_outlined,
                    size: 15,
                    color: _hover && enabled ? cs.primary : cs.onSurface,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '添加新账号',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _hover && enabled ? cs.primary : cs.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
