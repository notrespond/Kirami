// TEMPORARY DIAGNOSTIC PROBE — not part of the default unit-test run.
// Verifies that mpv actually accepted the anime network/buffer profile by
// reading each property back. `media_kit.setProperty` ignores libmpv errors,
// so readback is the only reliable evidence.
import 'dart:async';

import 'package:bilipure/core/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('anime mpv network profile is readable after apply', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final owner = Object();
    // VideoController completes its native initialization from a post-frame
    // callback. Pump a frame while PlayerEngine is being created, otherwise
    // setProperty waits forever for the video controller.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    final initializing = PlayerEngine.ensureInitialized(owner);
    var ready = false;
    unawaited(initializing.then((_) => ready = true));
    for (var index = 0; index < 100 && !ready; index++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await initializing;
    addTearDown(PlayerEngine.release);

    final applied = await PlayerEngine.applyAnimeNetworkProfile();
    debugPrint('PROBE applied=$applied');
    expect(applied['network-timeout'], isNotEmpty);
    expect(applied['demuxer-max-bytes'], isNotEmpty);
    expect(applied['demuxer-max-back-bytes'], isNotEmpty);
    expect(applied['demuxer-readahead-secs'], isNotEmpty);
    expect(applied['hls-bitrate'], isNotEmpty);
    expect(applied['force-seekable'], isNotEmpty);
    expect(applied['stream-lavf-o'], isNotEmpty);
    expect(applied['stream-lavf-o'], contains('reconnect'));
    expect(applied['stream-lavf-o'], contains('reconnect_on_http_error'));
    expect(applied['demuxer-lavf-o'], contains('http_persistent'));

    final relaxed = await PlayerEngine.applyAnimeNetworkProfile(
      verifySsl: false,
    );
    debugPrint('PROBE relaxed=$relaxed');
    expect(relaxed['stream-lavf-o'], contains('verify=0'));

    await PlayerEngine.restoreBaseNetworkProfile();
    final restored = await PlayerEngine.readNetworkProfile();
    debugPrint('PROBE restored=$restored');
    expect(restored['demuxer-max-bytes'], isNotEmpty);
    expect(restored['demuxer-readahead-secs'], isNotEmpty);
    expect(restored['stream-lavf-o'], contains('reconnect=0'));
    expect(
      restored['stream-lavf-o'],
      isNot(contains('reconnect_on_http_error')),
    );
    expect(restored['stream-lavf-o'], isNot(contains('verify=0')));
    expect(restored['demuxer-lavf-o'], contains('http_persistent=1'));

    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
