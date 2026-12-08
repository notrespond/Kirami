import 'dart:async';

import 'package:bilipure/core/content/vip_privilege_service.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/vip_privilege.dart';
import 'package:bilipure/ui/pages/vip/vip_benefits_dialog.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _annual = Account(
  mid: 7,
  name: '测试账号',
  avatarUrl: '',
  vip: VipInfo(
    type: 2,
    status: 1,
    labelText: '年度大会员',
    labelTheme: 'annual_vip',
  ),
);

const _monthly = Account(
  mid: 8,
  name: '月度账号',
  avatarUrl: '',
  vip: VipInfo(type: 1, status: 1),
);

const _inactive = Account(
  mid: 9,
  name: '未开通账号',
  avatarUrl: '',
  vip: VipInfo(type: 0, status: 0),
);

class _FakeVipService implements VipPrivilegeService {
  _FakeVipService(this.snapshot);

  VipPrivilegeSnapshot snapshot;
  Object? statusError;
  Object? receiveError;
  Completer<VipPrivilegeSnapshot>? pendingStatus;
  Completer<void>? pendingReceive;
  int statusCalls = 0;
  int receiveCalls = 0;
  final List<int> claimedTypes = [];

  @override
  Future<VipPrivilegeSnapshot> status({CancelToken? cancelToken}) async {
    statusCalls++;
    final pending = pendingStatus;
    if (pending != null) return pending.future;
    final error = statusError;
    if (error != null) throw error;
    return snapshot;
  }

  @override
  Future<void> receive(int type, {CancelToken? cancelToken}) async {
    receiveCalls++;
    claimedTypes.add(type);
    final pending = pendingReceive;
    if (pending != null) return pending.future;
    final error = receiveError;
    if (error != null) throw error;
  }

  @override
  Future<void> receiveBcoin({CancelToken? cancelToken}) =>
      receive(1, cancelToken: cancelToken);
}

VipPrivilegeSnapshot _bcoinSnapshot({
  required int state,
  int nextReceiveDays = 12,
  List<VipPrivilege> extra = const [],
}) {
  return VipPrivilegeSnapshot(
    isVip: true,
    entries: [
      VipPrivilege(
        type: 1,
        state: state,
        nextReceiveDays: nextReceiveDays,
        expiresAt: DateTime(2027, 1, 31),
      ),
      ...extra,
    ],
  );
}

Future<void> _open(
  WidgetTester tester,
  Account account,
  VipPrivilegeService service, {
  VoidCallback? onOpenCenter,
}) async {
  tester.view.physicalSize = const Size(900, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showVipBenefitsDialog(
                  context,
                  account,
                  serviceOverride: service,
                  onOpenCenter: onOpenCenter,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 240));
}

void main() {
  testWidgets(
    'annual dialog shows perks, privilege states and claims coupons',
    (tester) async {
      final fake = _FakeVipService(
        _bcoinSnapshot(
          state: 0,
          extra: [
            VipPrivilege(type: 2, state: 1, expiresAt: DateTime(2027, 1, 31)),
            VipPrivilege(type: 3, state: 2, expiresAt: DateTime(2026, 11, 30)),
          ],
        ),
      );
      var openedCenter = false;
      await _open(
        tester,
        _annual,
        fake,
        onOpenCenter: () => openedCenter = true,
      );

      final dialog = find.byKey(const Key('vip-benefits-dialog'));
      expect(dialog, findsOneWidget);
      expect(tester.getSize(dialog).width, 400);
      expect(find.text('年度大会员'), findsOneWidget);
      expect(find.text('4K 超清'), findsOneWidget);
      expect(find.text('杜比视界/全景声'), findsOneWidget);
      expect(find.text('高帧率'), findsOneWidget);
      expect(find.text('彩色弹幕'), findsOneWidget);
      expect(find.text('5 B 币券'), findsOneWidget);
      expect(find.text('会员购优惠券'), findsOneWidget);
      expect(find.text('漫画福利券'), findsOneWidget);
      expect(find.text('已领取'), findsOneWidget);
      expect(find.text('已过期'), findsOneWidget);
      expect(find.byKey(const Key('vip-bcoin-claim')), findsOneWidget);
      expect(fake.statusCalls, 1);

      await tester.tap(find.byKey(const Key('vip-bcoin-claim')));
      await tester.pump();
      expect(fake.receiveCalls, 1);
      expect(fake.claimedTypes, [1]);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('已领取 5 B 币券'), findsOneWidget);
      expect(find.text('已领取'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.byKey(const Key('vip-open-center')));
      await tester.pump();
      expect(openedCenter, isTrue);

      await tester.tap(find.byKey(const Key('vip-close')));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('monthly membership also queries monthly privileges', (
    tester,
  ) async {
    final fake = _FakeVipService(
      const VipPrivilegeSnapshot(
        isVip: true,
        entries: [VipPrivilege(type: 2, state: 0)],
      ),
    );
    await _open(tester, _monthly, fake);
    expect(find.byKey(const Key('vip-benefits-dialog')), findsOneWidget);
    expect(find.text('大会员'), findsOneWidget);
    expect(find.text('会员购优惠券'), findsOneWidget);
    expect(find.byKey(const Key('vip-claim-2')), findsOneWidget);
    expect(fake.statusCalls, 1);
    await tester.tap(find.byKey(const Key('vip-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('inactive membership shows subscription overview without query', (
    tester,
  ) async {
    final fake = _FakeVipService(_bcoinSnapshot(state: 0));
    await _open(tester, _inactive, fake);
    expect(find.text('未开通大会员'), findsOneWidget);
    expect(find.byKey(const Key('vip-inactive-card')), findsOneWidget);
    expect(find.byKey(const Key('vip-bcoin-claim')), findsNothing);
    expect(fake.statusCalls, 0);
    await tester.tap(find.byKey(const Key('vip-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('shows skeleton while loading and retries on failure', (
    tester,
  ) async {
    final completer = Completer<VipPrivilegeSnapshot>();
    final fake = _FakeVipService(_bcoinSnapshot(state: 0))
      ..pendingStatus = completer;
    await _open(tester, _annual, fake);
    expect(find.byKey(const Key('vip-privilege-skeleton')), findsOneWidget);

    fake.pendingStatus = null;
    completer.completeError(const BiliApiException(-352, '风控校验失败'));
    await tester.pump();
    expect(find.text('风控校验失败'), findsOneWidget);
    expect(find.byKey(const Key('vip-bcoin-retry')), findsOneWidget);

    await tester.tap(find.byKey(const Key('vip-bcoin-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('vip-bcoin-claim')), findsOneWidget);
    await tester.tap(find.byKey(const Key('vip-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('already-received code reconciles to claimed state', (
    tester,
  ) async {
    final fake = _FakeVipService(_bcoinSnapshot(state: 0))
      ..receiveError = const BiliApiException(69801, '你已领取过该权益');
    await _open(tester, _annual, fake);
    await tester.tap(find.byKey(const Key('vip-bcoin-claim')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('你已领取过该权益'), findsOneWidget);
    expect(find.text('已领取'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const Key('vip-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('claiming one privilege does not disable sibling buttons', (
    tester,
  ) async {
    final completer = Completer<void>();
    final fake = _FakeVipService(
      _bcoinSnapshot(
        state: 0,
        extra: const [VipPrivilege(type: 7, state: 0)],
      ),
    )..pendingReceive = completer;

    await _open(tester, _annual, fake);
    expect(find.text('课堂优惠券'), findsOneWidget);

    await tester.tap(find.byKey(const Key('vip-bcoin-claim')));
    await tester.pump();

    // Sibling button stays enabled (no global grey flash) while type=1 is in flight.
    final bcoinBtn = tester.widget<FilledButton>(
      find.byKey(const Key('vip-bcoin-claim')),
    );
    final siblingBtn = tester.widget<FilledButton>(
      find.byKey(const Key('vip-claim-7')),
    );
    expect(bcoinBtn.onPressed, isNotNull);
    expect(siblingBtn.onPressed, isNotNull);

    // Double-tap on the same in-flight button does not trigger duplicate receive.
    await tester.tap(find.byKey(const Key('vip-bcoin-claim')));
    await tester.pump();
    expect(fake.receiveCalls, 1);

    completer.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('已领取'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const Key('vip-close')));
    await tester.pumpAndSettle();
  });
}
