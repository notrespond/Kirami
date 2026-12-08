import 'dart:async';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class ControlledAuth extends AuthService {
  ControlledAuth(super.client);
  final calls = <Completer<Account?>>[];
  @override
  Future<Account?> account({CancelToken? cancelToken}) {
    final call = Completer<Account?>();
    calls.add(call);
    return call.future;
  }
}

void main() {
  const account = Account(
    mid: 1,
    name: '测试',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
  late ControlledAuth auth;
  late ProviderContainer container;
  setUp(() {
    auth = ControlledAuth(BiliDioClient(cookies: CookieService(CookieJar())));
    container = ProviderContainer(
      overrides: [authServiceProvider.overrideWith((ref) async => auth)],
    );
  });
  tearDown(() {
    container.dispose();
    auth.client.close();
  });
  Future<void> tick() => Future<void>.delayed(Duration.zero);

  test('late initial nav cannot overwrite a QR-confirmed account', () async {
    container.listen(accountProvider, (_, _) {});
    await tick();
    container.read(accountProvider.notifier).authenticated(account);
    auth.calls.single.complete(null);
    await tick();
    expect(container.read(accountProvider).asData!.value!.mid, 1);
  });

  test(
    'late initial network error cannot overwrite QR-confirmed account',
    () async {
      container.listen(accountProvider, (_, _) {});
      await tick();
      container.read(accountProvider.notifier).authenticated(account);
      auth.calls.single.completeError(StateError('old request failed'));
      await tick();
      expect(container.read(accountProvider).asData!.value!.mid, 1);
    },
  );

  test(
    'old refresh cannot sign an account back in after local logout',
    () async {
      container.listen(accountProvider, (_, _) {});
      await tick();
      auth.calls.single.complete(account);
      await container.read(accountProvider.future);
      final refresh = container.read(accountProvider.notifier).refresh();
      await tick();
      expect(container.read(accountProvider.notifier).lastAccount, account);
      container.read(accountProvider.notifier).signedOut();
      auth.calls.last.complete(account);
      await refresh;
      expect(container.read(accountProvider).asData!.value, isNull);
      expect(container.read(accountProvider.notifier).lastAccount, isNull);
    },
  );
}
