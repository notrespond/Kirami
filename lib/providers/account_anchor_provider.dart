import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which account entry currently owns the account surface (popover or page).
///
/// The top-bar capsule and the side-rail account pill must never light up
/// together: each MorphingAvatar only reacts to its own anchor.
enum AccountAnchor { none, topBar, sideRail }

bool isAccountLocation(String location) =>
    location == '/vip' || location.startsWith('/profile');

final accountAnchorProvider =
    NotifierProvider<AccountAnchorController, AccountAnchor>(
      AccountAnchorController.new,
    );

class AccountAnchorController extends Notifier<AccountAnchor> {
  @override
  AccountAnchor build() => AccountAnchor.none;

  void select(AccountAnchor value) {
    if (state != value) state = value;
  }

  void clear() => select(AccountAnchor.none);
}
