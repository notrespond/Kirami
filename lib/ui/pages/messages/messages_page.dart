import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/pili_loader.dart';
import '../../../models/message_models.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/message_provider.dart';
import '../../widgets/content_state.dart';
import '../vip/qr_login_dialog.dart';
import 'widgets/message_feed_list.dart';
import 'widgets/message_nav_sidebar.dart';
import 'widgets/whisper_split_view.dart';

/// Kirami Bilibili Message Center combining Fluent Design split navigation
/// with Material 3 tonal surfaces and expressive interactions.
class MessagesPage extends ConsumerStatefulWidget {
  const MessagesPage({
    super.key,
    this.initialCategory = MessageCategory.reply,
    this.initialTalkerId,
    this.initialTalkerName = '',
    this.initialTalkerAvatar = '',
  });

  final MessageCategory initialCategory;
  final int? initialTalkerId;
  final String initialTalkerName;
  final String initialTalkerAvatar;

  @override
  ConsumerState<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends ConsumerState<MessagesPage> {
  late MessageCategory _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialCategory;
    Future.microtask(() {
      if (mounted) {
        unawaited(ref.read(messageUnreadProvider.notifier).refresh());
      }
    });
  }

  @override
  void didUpdateWidget(covariant MessagesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory ||
        oldWidget.initialTalkerId != widget.initialTalkerId) {
      _selected = widget.initialCategory;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountState = ref.watch(accountProvider);
    final account = accountState.asData?.value;
    if (accountState.isLoading && account == null) {
      return const Center(child: PiliLoader.page(size: 28));
    }

    if (account == null) {
      return ContentState(
        icon: Icons.mark_chat_unread_outlined,
        title: '登录后查看消息与私信',
        description: '支持查看回复提醒、@我、收到的赞、系统通知，并与好友收发私信。',
        action: FilledButton.icon(
          onPressed: () => unawaited(showQrLogin(context)),
          icon: const Icon(Icons.login_rounded, size: 18),
          label: const Text('立即登录'),
        ),
      );
    }

    final unread =
        ref.watch(messageUnreadProvider).asData?.value ??
        const MessageUnreadSummary();

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactNav = constraints.maxWidth < 720;
        final narrowWhisper = constraints.maxWidth < 960;
        final content = _selected == MessageCategory.whisper
            ? WhisperSplitView(
                narrowLayout: narrowWhisper,
                initialTalkerId: widget.initialTalkerId,
                initialTalkerName: widget.initialTalkerName,
                initialTalkerAvatar: widget.initialTalkerAvatar,
              )
            : MessageFeedList(category: _selected);

        if (compactNav) {
          return Column(
            children: [
              MessageNavSidebar(
                selected: _selected,
                unread: unread,
                compact: true,
                onSelect: (cat) => setState(() => _selected = cat),
              ),
              Expanded(child: content),
            ],
          );
        }

        return Row(
          children: [
            MessageNavSidebar(
              selected: _selected,
              unread: unread,
              compact: false,
              onSelect: (cat) => setState(() => _selected = cat),
            ),
            Expanded(child: content),
          ],
        );
      },
    );
  }
}
