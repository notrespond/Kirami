import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/update/changelog_repository.dart';
import '../models/update_manifest.dart';

final changelogRepositoryProvider = Provider<ChangelogRepository>(
  (ref) => BiliChangelogRepository(),
);

final changelogProvider =
    AsyncNotifierProvider<ChangelogController, List<UpdateRelease>>(
      ChangelogController.new,
    );

class ChangelogController extends AsyncNotifier<List<UpdateRelease>> {
  @override
  Future<List<UpdateRelease>> build() async {
    final repository = ref.watch(changelogRepositoryProvider);
    final local = await repository.loadLocal();
    // Show the bundled history immediately; merge the optional remote log when
    // it arrives so offline/up-to-date users never see an empty dialog.
    unawaited(_mergeRemote(repository));
    return local;
  }

  Future<void> _mergeRemote(ChangelogRepository repository) async {
    try {
      final remote = await repository.fetchRemote();
      if (!ref.mounted || remote.isEmpty) return;
      final local = state.asData?.value ?? const <UpdateRelease>[];
      state = AsyncData(mergeChangelog([local, remote]));
    } catch (error) {
      debugPrint('[update] remote changelog failed: $error');
    }
  }

  Future<void> refresh() async {
    final repository = ref.read(changelogRepositoryProvider);
    final local = await repository.loadLocal();
    if (ref.mounted) state = AsyncData(local);
    unawaited(_mergeRemote(repository));
  }
}
