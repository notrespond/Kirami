import 'package:flutter/material.dart';

import '../../core/network/api_exception.dart';
import 'pili_segmented_control.dart';
import 'bili_text_field.dart';

class FavoriteFolderDraft {
  const FavoriteFolderDraft({
    required this.title,
    required this.intro,
    required this.isPrivate,
  });

  final String title;
  final String intro;
  final bool isPrivate;
}

/// Matte editor shared by the profile page and the folder detail page.
///
/// The dialog stays open while [onSubmit] runs, so a failed request keeps the
/// user's input and shows the API error inline instead of closing silently.
Future<bool> showFavoriteFolderEditor(
  BuildContext context, {
  String initialTitle = '',
  String initialIntro = '',
  bool initialPrivate = false,
  bool creating = false,
  required Future<void> Function(FavoriteFolderDraft draft) onSubmit,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.46),
    barrierDismissible: false,
    builder: (context) => _FavoriteFolderEditorDialog(
      initialTitle: initialTitle,
      initialIntro: initialIntro,
      initialPrivate: initialPrivate,
      creating: creating,
      onSubmit: onSubmit,
    ),
  );
  return result == true;
}

Future<bool> showFavoriteConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final cs = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.46),
    builder: (context) => _FavoriteDialogShell(
      key: const Key('favorite-confirm-dialog'),
      icon: Icons.warning_amber_rounded,
      accent: cs.error,
      title: title,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: TextStyle(
              fontSize: 12,
              height: 1.55,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('favorite-confirm-cancel'),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('favorite-confirm-action'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return result == true;
}

String favoriteErrorMessage(Object error) {
  if (error is BiliApiException) return error.message;
  if (error is StateError) return error.message;
  if (error is FormatException) return error.message;
  return '$error';
}

class _FavoriteFolderEditorDialog extends StatefulWidget {
  const _FavoriteFolderEditorDialog({
    required this.initialTitle,
    required this.initialIntro,
    required this.initialPrivate,
    required this.creating,
    required this.onSubmit,
  });

  final String initialTitle;
  final String initialIntro;
  final bool initialPrivate;
  final bool creating;
  final Future<void> Function(FavoriteFolderDraft draft) onSubmit;

  @override
  State<_FavoriteFolderEditorDialog> createState() =>
      _FavoriteFolderEditorDialogState();
}

class _FavoriteFolderEditorDialogState
    extends State<_FavoriteFolderEditorDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.initialTitle,
  );
  late final TextEditingController _intro = TextEditingController(
    text: widget.initialIntro,
  );
  late bool _private = widget.initialPrivate;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _intro.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final title = _title.text.trim();
    if (title.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        FavoriteFolderDraft(
          title: title,
          intro: _intro.text.trim(),
          isPrivate: _private,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = favoriteErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _FavoriteDialogShell(
      key: const Key('favorite-folder-editor'),
      icon: widget.creating
          ? Icons.create_new_folder_outlined
          : Icons.edit_outlined,
      title: widget.creating ? '新建收藏夹' : '编辑收藏夹',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _FieldLabel('名称'),
          const SizedBox(height: 6),
          BiliTextField(
            controller: _title,
            hintText: '收藏夹名称',
            autofocus: widget.creating,
            fieldKey: const Key('favorite-folder-title-field'),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          _FieldLabel('简介（选填）'),
          const SizedBox(height: 6),
          BiliTextField(
            controller: _intro,
            hintText: '简单介绍一下这个收藏夹',
            fieldKey: const Key('favorite-folder-intro-field'),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _FieldLabel('可见性'),
              const Spacer(),
              PiliSegmentedControl<bool>(
                values: const [false, true],
                selected: _private,
                label: (value) => value ? '私密' : '公开',
                onSelected: (value) {
                  if (_submitting) return;
                  setState(() => _private = value);
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _private ? '私密收藏夹仅自己可见。' : '公开收藏夹会展示在你的个人空间。',
            style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              key: const Key('favorite-folder-editor-error'),
              style: TextStyle(fontSize: 10.5, color: cs.error),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('favorite-folder-cancel'),
                onPressed: _submitting
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('favorite-folder-submit'),
                onPressed: _submitting || _title.text.trim().isEmpty
                    ? null
                    : _submit,
                child: Text(
                  _submitting ? '保存中…' : (widget.creating ? '创建' : '保存'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w500,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class _FavoriteDialogShell extends StatelessWidget {
  const _FavoriteDialogShell({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.accent,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final color = accent ?? cs.primary;
    final shellColor = dark ? const Color(0xFF1B1B1F) : Colors.white;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: shellColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.38 : 0.18),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, size: 17, color: color),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
