import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/player/bili_playback_service.dart';
import '../core/player/video_action_service.dart';
import 'app_providers.dart';

final playbackServiceProvider = FutureProvider<BiliPlaybackService>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return BiliPlaybackService(client);
});

final videoActionServiceProvider = FutureProvider<VideoActionService>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return BiliVideoActionService(client);
});

final immersivePlayerProvider =
    NotifierProvider<ImmersivePlayerController, bool>(
      ImmersivePlayerController.new,
    );

class ImmersivePlayerController extends Notifier<bool> {
  @override
  bool build() => false;

  void setValue(bool value) => state = value;
}

final monitorModeProvider = NotifierProvider<MonitorModeController, bool>(
  MonitorModeController.new,
);

class MonitorModeController extends Notifier<bool> {
  @override
  bool build() => false;

  void setValue(bool value) => state = value;
  void toggle() => state = !state;
}
