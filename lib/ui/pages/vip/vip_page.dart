import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/account.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../core/webview/vip_webview_service.dart';
import '../../widgets/account_avatar.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import '../../widgets/m3_widgets.dart';
import 'qr_login_dialog.dart';
import 'vip_checkout_dialog.dart';

class VipPage extends ConsumerStatefulWidget {
  const VipPage({super.key});
  @override
  ConsumerState<VipPage> createState() => _VipPageState();
}

class _VipPageState extends ConsumerState<VipPage> {
  bool _busy = false;

  Future<void> _login() async {
    setState(() => _busy = true);
    var loggedIn = false;
    try {
      loggedIn = await showQrLogin(context) == true;
      if (loggedIn == true) {
        await VipWebviewService.clearIfInitialized();
      }
    } catch (_) {
      if (mounted) {
        PiliToast.show(context, loggedIn ? '登录成功。请重新打开会员页面。' : '无法打开登录，请稍后重试。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkout() async {
    setState(() => _busy = true);
    try {
      final client = await ref.read(biliClientProvider.future);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => VipCheckoutDialog(
          cookies: client.cookies,
          onRefresh: () => ref.read(accountProvider.notifier).refresh(),
        ),
      );
      if (mounted) await ref.read(accountProvider.notifier).refresh();
    } catch (_) {
      if (mounted) {
        PiliToast.show(context, '暂时无法打开官方收银台，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    setState(() => _busy = true);
    try {
      final client = await ref.read(biliClientProvider.future);
      await VipWebviewService.clearSession();
      await client.cookies.clearSession();
      if (mounted) ref.read(accountProvider.notifier).signedOut();
    } catch (_) {
      if (mounted) {
        PiliToast.show(context, '退出未完成，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(accountProvider);
    final account =
        state.asData?.value ?? ref.read(accountProvider.notifier).lastAccount;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '账号与大会员',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w500),
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新账号状态',
                      onPressed: _busy || state.isLoading
                          ? null
                          : () => ref.read(accountProvider.notifier).refresh(),
                      icon: const Icon(Icons.refresh_rounded, size: 21),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                M3Surface(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          AccountAvatar(account: account, size: 48),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  account?.name ??
                                      (state.isLoading
                                          ? '正在加载账号…'
                                          : state.hasError
                                          ? '账号暂不可用'
                                          : '未登录'),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w500),
                                ),
                                if (account != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'UID ${account.mid}',
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      if (account == null) ...[
                        FilledButton.icon(
                          key: const Key('login-button'),
                          onPressed: _busy ? null : _login,
                          icon: const Icon(Icons.qr_code_rounded, size: 18),
                          label: const Text('扫码登录'),
                        ),
                      ] else
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            TextButton.icon(
                              onPressed: _busy ? null : _login,
                              icon: const Icon(
                                Icons.switch_account_outlined,
                                size: 18,
                              ),
                              label: const Text('切换账号'),
                            ),
                            TextButton(
                              onPressed: _busy ? null : _logout,
                              child: const Text('退出账号'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                if (state.hasError) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: scheme.error,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          '无法刷新账号，请稍后重试。',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      TextButton(
                        onPressed: () => ref.invalidate(accountProvider),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ],
                if (account != null) ...[
                  const SizedBox(height: 20),
                  M3Surface(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.workspace_premium_outlined,
                              color: scheme.primary,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                account.vip.label,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w500),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _expiry(account.vip),
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          key: const Key('vip-checkout-button'),
                          onPressed: _busy || state.hasError ? null : _checkout,
                          child: Text(account.vip.isActive ? '续费大会员' : '开通大会员'),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '在哔哩哔哩官方页面选择套餐并支付。',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _expiry(VipInfo vip) {
    final date = vip.expiresAt;
    if (date == null) return vip.isActive ? '到期时间暂不可用' : '尚未开通大会员';
    final value =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return vip.isActive ? '有效期至：$value' : '上次到期：$value';
  }
}
