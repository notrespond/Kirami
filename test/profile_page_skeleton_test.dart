import 'dart:async';

import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/ui/pages/profile/profile_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _AnonymousAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

void main() {
  testWidgets('profile page paints preview identity before space data', (
    tester,
  ) async {
    final pending = Completer<ProfileInfo>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          profileInfoProvider(42).overrideWith((ref) => pending.future),
        ],
        child: MaterialApp(home: ProfilePage(mid: 42, previewName: '测试 UP')),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('profile-loading-skeleton')), findsNothing);
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byKey(const Key('profile-loading-skeleton')), findsOneWidget);
    expect(find.text('测试 UP'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
