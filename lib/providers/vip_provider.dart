import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/vip_privilege_service.dart';
import 'app_providers.dart';

final vipPrivilegeServiceProvider = FutureProvider<VipPrivilegeService>((
  ref,
) async {
  final client = await ref.watch(biliClientProvider.future);
  return BiliVipPrivilegeService(client);
});
