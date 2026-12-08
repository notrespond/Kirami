import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/content/content_text.dart';
import '../../core/player/video_action_service.dart';
import '../../core/widgets/pili_text_context_menu.dart';
import '../../core/widgets/pili_toast.dart';
import 'bili_text_field.dart';
import 'favorite_folder_dialogs.dart';
import 'pili_segmented_control.dart';

class CoinChoice {
  const CoinChoice({required this.count, required this.selectLike});

  final int count;
  final bool selectLike;
}

class FavoriteChoice {
  const FavoriteChoice({required this.selectedIds});

  final Set<int> selectedIds;
}

Future<CoinChoice?> showCoinModal(
  BuildContext context, {
  required int? balance,
  required int coinGiven,
  required bool liked,
}) => showDialog<CoinChoice>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.42),
  builder: (context) =>
      _CoinModal(balance: balance, coinGiven: coinGiven, liked: liked),
);

Future<FavoriteChoice?> showFavoriteModal(
  BuildContext context, {
  required List<FavoriteFolder> folders,
  required bool stateKnown,
  Future<FavoriteFolder> Function(String title, String intro, bool isPrivate)?
  onCreateFolder,
}) => showDialog<FavoriteChoice>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.42),
  builder: (context) => _FavoriteModal(
    folders: folders,
    stateKnown: stateKnown,
    onCreateFolder: onCreateFolder,
  ),
);

Future<void> showShareModal(
  BuildContext context, {
  required String title,
  required String bvid,
  required Duration position,
  required Future<void> Function(String text) onDynamic,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.42),
  builder: (context) => _ShareModal(
    title: title,
    bvid: bvid,
    position: position,
    onDynamic: onDynamic,
  ),
);

class _CoinModal extends StatefulWidget {
  const _CoinModal({
    required this.balance,
    required this.coinGiven,
    required this.liked,
  });

  final int? balance;
  final int coinGiven;
  final bool liked;

  @override
  State<_CoinModal> createState() => _CoinModalState();
}

class _CoinModalState extends State<_CoinModal> {
  int _count = 1;
  bool _selectLike = true;

  bool get _enough => widget.balance == null || widget.balance! >= _count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _MatteDialog(
      width: 430,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.monetization_on_outlined, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '投币',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
              ),
              const Spacer(),
              Text(
                widget.balance == null ? '余额未知' : '硬币余额 ${widget.balance}',
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _CoinOption(
                  count: 1,
                  selected: _count == 1,
                  enabled: widget.balance == null || widget.balance! >= 1,
                  onTap: () => setState(() => _count = 1),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _CoinOption(
                  count: 2,
                  selected: _count == 2,
                  enabled: widget.balance == null || widget.balance! >= 2,
                  onTap: () => setState(() => _count = 2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _selectLike,
            onChanged: (value) => setState(() => _selectLike = value ?? false),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('同时点赞该视频', style: TextStyle(fontSize: 12)),
            subtitle: widget.liked
                ? Text(
                    '当前已点赞',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 8),
          Text(
            '本次将投 $_count 枚硬币，已投 ${widget.coinGiven} 枚。',
            style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('coin-confirm'),
                onPressed: _enough
                    ? () => Navigator.of(
                        context,
                      ).pop(CoinChoice(count: _count, selectLike: _selectLike))
                    : null,
                child: Text(_enough ? '确认投币' : '余额不足'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CoinOption extends StatelessWidget {
  const _CoinOption({
    required this.count,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final int count;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected ? cs.secondaryContainer : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? cs.primary : cs.outlineVariant),
        ),
        child: Column(
          children: [
            Icon(
              Icons.monetization_on_rounded,
              size: 24,
              color: enabled
                  ? (selected ? cs.primary : cs.onSurfaceVariant)
                  : cs.onSurfaceVariant.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 6),
            Text(
              '$count 枚硬币',
              style: TextStyle(
                color: enabled
                    ? (selected ? cs.onSecondaryContainer : cs.onSurface)
                    : cs.onSurfaceVariant.withValues(alpha: 0.55),
                fontSize: 12,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FavoriteModal extends StatefulWidget {
  const _FavoriteModal({
    required this.folders,
    required this.stateKnown,
    this.onCreateFolder,
  });

  final List<FavoriteFolder> folders;
  final bool stateKnown;
  final Future<FavoriteFolder> Function(
    String title,
    String intro,
    bool isPrivate,
  )?
  onCreateFolder;

  @override
  State<_FavoriteModal> createState() => _FavoriteModalState();
}

class _FavoriteModalState extends State<_FavoriteModal> {
  late final List<FavoriteFolder> _folders = [...widget.folders];
  late final Set<int> _selected = {
    for (final folder in widget.folders)
      if (folder.selected) folder.id,
  };
  final _title = TextEditingController();
  final _intro = TextEditingController();
  bool _showCreate = false;
  bool _creating = false;
  bool _isPrivate = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _intro.dispose();
    super.dispose();
  }

  void _toggle(int id, bool selected) {
    setState(() {
      if (selected) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  Future<void> _createFolder() async {
    final onCreate = widget.onCreateFolder;
    final title = _title.text.trim();
    if (onCreate == null || _creating || title.isEmpty) return;
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final folder = await onCreate(title, _intro.text.trim(), _isPrivate);
      if (!mounted) return;
      setState(() {
        _folders.insert(0, folder.copyWith(selected: true));
        _selected.add(folder.id);
        _showCreate = false;
        _creating = false;
        _title.clear();
        _intro.clear();
        _isPrivate = false;
      });
      PiliToast.show(
        context,
        '收藏夹「${folder.title.isEmpty ? title : folder.title}」已创建',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      final message = favoriteErrorMessage(error);
      setState(() {
        _creating = false;
        _error = message;
      });
      PiliToast.show(
        context,
        '创建收藏夹失败：$message',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _MatteDialog(
      width: 470,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.bookmark_border_rounded, color: cs.primary),
                  const SizedBox(width: 8),
                  const Text(
                    '收藏到收藏夹',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                  const Spacer(),
                  Text(
                    '${_folders.length} 个收藏夹',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (!widget.stateKnown) ...[
                const SizedBox(height: 8),
                Text(
                  '未能确认当前收藏关系，本次只会添加所选收藏夹。',
                  style: TextStyle(fontSize: 10.5, color: cs.error),
                ),
              ],
              const SizedBox(height: 8),
              if (_folders.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                    child: Text(
                      '暂无可用收藏夹',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                for (final folder in _folders)
                  _FolderChoiceRow(
                    key: Key('favorite-folder-${folder.id}'),
                    folder: folder,
                    selected: _selected.contains(folder.id),
                    onChanged: (value) => _toggle(folder.id, value),
                  ),
              const SizedBox(height: 10),
              if (widget.onCreateFolder != null) ...[
                Divider(height: 1, color: cs.outlineVariant),
                const SizedBox(height: 6),
                TextButton.icon(
                  key: const Key('favorite-create-toggle'),
                  onPressed: _creating
                      ? null
                      : () => setState(() {
                          _showCreate = !_showCreate;
                          _error = null;
                        }),
                  icon: Icon(
                    _showCreate ? Icons.remove_rounded : Icons.add_rounded,
                    size: 16,
                  ),
                  label: Text(_showCreate ? '收起新建' : '新建收藏夹'),
                ),
                if (_showCreate) ...[
                  const SizedBox(height: 6),
                  BiliTextField(
                    controller: _title,
                    hintText: '收藏夹名称（必填）',
                    autofocus: true,
                    fieldKey: const Key('favorite-create-title'),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  BiliTextField(
                    controller: _intro,
                    hintText: '简介（选填）',
                    fieldKey: const Key('favorite-create-intro'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        '可见性',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      PiliSegmentedControl<bool>(
                        values: const [false, true],
                        selected: _isPrivate,
                        label: (value) => value ? '私密' : '公开',
                        onSelected: _creating
                            ? (_) {}
                            : (value) => setState(() => _isPrivate = value),
                      ),
                    ],
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      key: const Key('favorite-create-error'),
                      style: TextStyle(fontSize: 10.5, color: cs.error),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _creating
                            ? null
                            : () => setState(() => _showCreate = false),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 6),
                      FilledButton(
                        key: const Key('favorite-create-submit'),
                        onPressed: _creating || _title.text.trim().isEmpty
                            ? null
                            : _createFolder,
                        child: Text(_creating ? '创建中…' : '创建'),
                      ),
                    ],
                  ),
                ],
              ],
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('favorite-confirm'),
                    onPressed: () =>
                        Navigator.of(context)
                            .pop(FavoriteChoice(selectedIds: {..._selected})),
                    child: const Text('确认收藏'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderChoiceRow extends StatelessWidget {
  const _FolderChoiceRow({
    super.key,
    required this.folder,
    required this.selected,
    required this.onChanged,
  });

  final FavoriteFolder folder;
  final bool selected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => onChanged(!selected),
        borderRadius: BorderRadius.circular(9),
        hoverColor: cs.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? cs.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: selected ? cs.primary : cs.outline,
                    width: 1.2,
                  ),
                ),
                child: selected
                    ? Icon(Icons.check_rounded, size: 13, color: cs.onPrimary)
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            folder.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _PrivacyBadge(isPrivate: folder.isPrivate),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${folder.count} 个内容',
                      style: TextStyle(
                        fontSize: 10,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyBadge extends StatelessWidget {
  const _PrivacyBadge({required this.isPrivate});

  final bool isPrivate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isPrivate
            ? cs.primary.withValues(alpha: 0.12)
            : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        isPrivate ? '私密' : '公开',
        style: TextStyle(
          fontSize: 9,
          height: 1,
          fontWeight: FontWeight.w500,
          color: isPrivate ? cs.primary : cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _ShareModal extends StatefulWidget {
  const _ShareModal({
    required this.title,
    required this.bvid,
    required this.position,
    required this.onDynamic,
  });

  final String title;
  final String bvid;
  final Duration position;
  final Future<void> Function(String text) onDynamic;

  @override
  State<_ShareModal> createState() => _ShareModalState();
}

class _ShareModalState extends State<_ShareModal> {
  bool _includeTime = true;
  bool _posting = false;
  String? _notice;
  String? _error;

  String get _videoUrl =>
      'https://www.bilibili.com/video/${widget.bvid}'
      '${_includeTime ? '?t=${widget.position.inSeconds}' : ''}';

  String get _shareText => '${widget.title} $_videoUrl';

  String get _markdown => '[${widget.title}]($_videoUrl)';

  Future<void> _copy(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    setState(() {
      _notice = message;
      _error = null;
    });
  }

  Future<void> _postDynamic() async {
    if (_posting) return;
    setState(() {
      _posting = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.onDynamic(_shareText);
      if (!mounted) return;
      setState(() {
        _posting = false;
        _notice = '已转发至动态';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _posting = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _MatteDialog(
      width: 470,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.share_rounded, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '分享视频',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
              ),
              const Spacer(),
              Text(
                formatSeconds(widget.position.inSeconds),
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(9),
            ),
            child: SelectableText(
              _videoUrl,
              contextMenuBuilder: buildPiliEditableContextMenu,
              style: TextStyle(
                fontSize: 11,
                color: cs.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _includeTime,
            onChanged: (value) => setState(() {
              _includeTime = value ?? false;
              _notice = null;
              _error = null;
            }),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              '包含当前播放时间点 (${formatSeconds(widget.position.inSeconds)})',
              style: const TextStyle(fontSize: 11),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _ShareAction(
                key: const Key('share-copy-link'),
                icon: Icons.link_rounded,
                label: '复制链接',
                onTap: () => _copy(_videoUrl, '链接已复制'),
              ),
              _ShareAction(
                key: const Key('share-copy-bv'),
                icon: Icons.copy_rounded,
                label: '仅复制 BV 号',
                onTap: () => _copy(widget.bvid, 'BV 号已复制'),
              ),
              _ShareAction(
                key: const Key('share-copy-markdown'),
                icon: Icons.code_rounded,
                label: 'Markdown',
                onTap: () => _copy(_markdown, 'Markdown 已复制'),
              ),
              _ShareAction(
                key: const Key('share-to-dynamic'),
                icon: Icons.dynamic_feed_outlined,
                label: _posting ? '转发中…' : '转发至动态',
                onTap: _posting ? null : _postDynamic,
              ),
            ],
          ),
          if (_notice != null) ...[
            const SizedBox(height: 10),
            Text(_notice!, style: TextStyle(fontSize: 10.5, color: cs.primary)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(fontSize: 10.5, color: cs.error)),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShareAction extends StatelessWidget {
  const _ShareAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: Icon(icon, size: 14, color: cs.primary),
      label: Text(label, style: const TextStyle(fontSize: 10.5)),
    );
  }
}

class _MatteDialog extends StatelessWidget {
  const _MatteDialog({required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Container(
          key: const Key('video-action-dialog'),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF1B1B1F) : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.08),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.38 : 0.18),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}
