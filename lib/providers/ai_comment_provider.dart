import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/comment/ai_comment_detector.dart';
import '../core/comment/ai_comment_memory_store.dart';
import 'app_settings_provider.dart';

final aiCommentMemoryStoreProvider = Provider<AiCommentMemoryStore>(
  (ref) => AiCommentMemoryStore(),
);

final aiCommentDetectorProvider = Provider<AiCommentDetector>(
  (ref) => AiCommentDetector(),
);

final aiCommentConfigProvider = Provider<AiCommentConfig>((ref) {
  final settings = ref.watch(appSettingsProvider);
  return settings.aiCommentConfig;
});

final aiCommentMemoryProvider =
    AsyncNotifierProvider<AiCommentMemoryController, AiCommentMemoryState>(
      AiCommentMemoryController.new,
    );

class AiCommentMemoryController extends AsyncNotifier<AiCommentMemoryState> {
  Timer? _flushTimer;

  @override
  Future<AiCommentMemoryState> build() async {
    ref.onDispose(() {
      _flushTimer?.cancel();
    });
    final store = ref.watch(aiCommentMemoryStoreProvider);
    return store.load();
  }

  AiCommentMemoryState get _current =>
      state.asData?.value ?? AiCommentMemoryState();

  Future<void> allowMid(int mid) async {
    if (mid <= 0) return;
    final next = _current.allowMid(mid);
    state = AsyncData(next);
    _flushTimer?.cancel();
    await ref.read(aiCommentMemoryStoreProvider).save(next);
  }

  void recordOffenders(Iterable<int> mids) {
    final current = _current;
    final next = current.recordOffenders(mids);
    if (identical(next, current)) return;
    state = AsyncData(next);
    _scheduleFlush(next);
  }

  Future<void> clearOffenders() async {
    final current = _current;
    final next = current.clearOffenders();
    if (identical(next, current)) return;
    state = AsyncData(next);
    _flushTimer?.cancel();
    await ref.read(aiCommentMemoryStoreProvider).save(next);
  }

  void _scheduleFlush(AiCommentMemoryState snapshot) {
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(milliseconds: 350), () {
      if (!ref.mounted) return;
      final store = ref.read(aiCommentMemoryStoreProvider);
      unawaited(store.save(snapshot));
    });
  }
}
