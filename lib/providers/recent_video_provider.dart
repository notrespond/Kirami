import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/player/video_link.dart';
import '../models/player_route_preview.dart';

/// Immutable record of a recently opened UGC video (`/player`).
class RecentVideoEntry {
  const RecentVideoEntry({
    required this.bvid,
    this.aid = 0,
    this.cid,
    this.title = '',
    this.ownerName = '',
    this.ownerAvatar = '',
    this.ownerMid = 0,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.completed = false,
  });

  final String bvid;
  final int aid;
  final int? cid;
  final String title;
  final String ownerName;
  final String ownerAvatar;
  final int ownerMid;
  final Duration position;
  final Duration duration;
  final bool completed;

  int? get resumeSeconds {
    if (completed) return null;
    if (position < const Duration(seconds: 3)) return null;
    if (duration > Duration.zero &&
        position >= duration - const Duration(seconds: 2)) {
      return null;
    }
    return position.inSeconds;
  }

  /// Target route URI for returning to this video. Deliberately omits
  /// `playlist=watchlater` so returning after clearing Watch Later does not
  /// auto-advance into a cleared queue.
  String get routeUri {
    final seconds = resumeSeconds;
    return Uri(
      path: '/player',
      queryParameters: {
        'bvid': bvid,
        if (cid != null && cid! > 0) 'cid': '$cid',
        if (seconds != null) 't': '$seconds',
      },
    ).toString();
  }

  PlayerRoutePreview? toPreview() {
    if (title.isEmpty && ownerName.isEmpty && aid <= 0) return null;
    return PlayerRoutePreview(
      bvid: bvid,
      aid: aid,
      cid: cid ?? 0,
      title: title,
      upName: ownerName,
      upAvatar: ownerAvatar,
      upMid: ownerMid,
    );
  }

  RecentVideoEntry copyWith({
    String? bvid,
    int? aid,
    int? cid,
    String? title,
    String? ownerName,
    String? ownerAvatar,
    int? ownerMid,
    Duration? position,
    Duration? duration,
    bool? completed,
  }) => RecentVideoEntry(
    bvid: bvid ?? this.bvid,
    aid: aid ?? this.aid,
    cid: cid ?? this.cid,
    title: title ?? this.title,
    ownerName: ownerName ?? this.ownerName,
    ownerAvatar: ownerAvatar ?? this.ownerAvatar,
    ownerMid: ownerMid ?? this.ownerMid,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    completed: completed ?? this.completed,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RecentVideoEntry &&
          runtimeType == other.runtimeType &&
          bvid == other.bvid &&
          aid == other.aid &&
          cid == other.cid &&
          title == other.title &&
          ownerName == other.ownerName &&
          ownerAvatar == other.ownerAvatar &&
          ownerMid == other.ownerMid &&
          position == other.position &&
          duration == other.duration &&
          completed == other.completed;

  @override
  int get hashCode => Object.hash(
    bvid,
    aid,
    cid,
    title,
    ownerName,
    ownerAvatar,
    ownerMid,
    position,
    duration,
    completed,
  );
}

class RecentVideoState {
  const RecentVideoState({this.entries = const []});

  final List<RecentVideoEntry> entries;

  /// Returns the target video for the title-bar "return to previous video"
  /// action. Outside `/player` (`currentPlayerBvid == null`) returns the most
  /// recently watched entry; inside `/player` returns the latest entry whose
  /// BV ID differs from [currentPlayerBvid].
  RecentVideoEntry? returnTarget({String? currentPlayerBvid}) {
    if (entries.isEmpty) return null;
    final active = currentPlayerBvid == null
        ? null
        : extractBvid(currentPlayerBvid);
    if (active == null) return entries.last;
    for (var i = entries.length - 1; i >= 0; i--) {
      if (entries[i].bvid != active) return entries[i];
    }
    return null;
  }
}

final recentVideoProvider =
    NotifierProvider<RecentVideoController, RecentVideoState>(
      RecentVideoController.new,
    );

class RecentVideoController extends Notifier<RecentVideoState> {
  static const int maxEntries = 20;

  @override
  RecentVideoState build() => const RecentVideoState();

  void recordOpen({
    required String bvid,
    int aid = 0,
    int? cid,
    String title = '',
    String ownerName = '',
    String ownerAvatar = '',
    int ownerMid = 0,
    Duration? initialPosition,
  }) {
    if (!ref.mounted) return;
    final normalized = extractBvid(bvid);
    if (normalized == null) return;
    final validCid = cid != null && cid > 0 ? cid : null;
    final validAid = aid > 0 ? aid : null;
    final hasInitialPos =
        initialPosition != null && initialPosition > Duration.zero;
    final cleanTitle = title.trim();
    final cleanOwnerName = ownerName.trim();
    final cleanOwnerAvatar = ownerAvatar.trim();

    if (state.entries.isNotEmpty && state.entries.last.bvid == normalized) {
      final last = state.entries.last;
      final merged = last.copyWith(
        aid: validAid ?? last.aid,
        cid: validCid ?? last.cid,
        title: cleanTitle.isNotEmpty ? cleanTitle : last.title,
        ownerName: cleanOwnerName.isNotEmpty ? cleanOwnerName : last.ownerName,
        ownerAvatar: cleanOwnerAvatar.isNotEmpty
            ? cleanOwnerAvatar
            : last.ownerAvatar,
        ownerMid: ownerMid > 0 ? ownerMid : last.ownerMid,
        position: hasInitialPos ? initialPosition : last.position,
        completed: hasInitialPos ? false : last.completed,
      );
      if (merged == last) return;
      final next = [...state.entries.sublist(0, state.entries.length - 1), merged];
      state = RecentVideoState(entries: List.unmodifiable(next));
      return;
    }

    RecentVideoEntry? previous;
    final next = <RecentVideoEntry>[];
    for (final entry in state.entries) {
      if (entry.bvid == normalized) {
        previous = entry;
      } else {
        next.add(entry);
      }
    }
    final created = RecentVideoEntry(
      bvid: normalized,
      aid: validAid ?? previous?.aid ?? 0,
      cid: validCid ?? previous?.cid,
      title: cleanTitle.isNotEmpty ? cleanTitle : (previous?.title ?? ''),
      ownerName: cleanOwnerName.isNotEmpty
          ? cleanOwnerName
          : (previous?.ownerName ?? ''),
      ownerAvatar: cleanOwnerAvatar.isNotEmpty
          ? cleanOwnerAvatar
          : (previous?.ownerAvatar ?? ''),
      ownerMid: ownerMid > 0 ? ownerMid : (previous?.ownerMid ?? 0),
      position: hasInitialPos ? initialPosition : Duration.zero,
      duration: previous?.duration ?? Duration.zero,
      completed: false,
    );
    next.add(created);
    if (next.length > maxEntries) {
      next.removeRange(0, next.length - maxEntries);
    }
    state = RecentVideoState(entries: List.unmodifiable(next));
  }

  /// Updates metadata/progress for an existing entry only. Never re-pushes a
  /// video that was popped by [consumeReturnTarget].
  void updateSnapshot({
    required String bvid,
    int? aid,
    int? cid,
    String? title,
    String? ownerName,
    String? ownerAvatar,
    int? ownerMid,
    Duration? position,
    Duration? duration,
    bool? completed,
  }) {
    if (!ref.mounted) return;
    final normalized = extractBvid(bvid);
    if (normalized == null) return;
    final index = state.entries.lastIndexWhere((e) => e.bvid == normalized);
    if (index < 0) return;

    final existing = state.entries[index];
    final cleanTitle = title?.trim();
    final cleanOwnerName = ownerName?.trim();
    final cleanOwnerAvatar = ownerAvatar?.trim();
    final merged = existing.copyWith(
      aid: aid != null && aid > 0 ? aid : existing.aid,
      cid: cid != null && cid > 0 ? cid : existing.cid,
      title: cleanTitle != null && cleanTitle.isNotEmpty
          ? cleanTitle
          : existing.title,
      ownerName: cleanOwnerName != null && cleanOwnerName.isNotEmpty
          ? cleanOwnerName
          : existing.ownerName,
      ownerAvatar: cleanOwnerAvatar != null && cleanOwnerAvatar.isNotEmpty
          ? cleanOwnerAvatar
          : existing.ownerAvatar,
      ownerMid: ownerMid != null && ownerMid > 0 ? ownerMid : existing.ownerMid,
      position: position ?? existing.position,
      duration: duration ?? existing.duration,
      completed: completed ?? existing.completed,
    );
    if (merged == existing) return;
    final next = List<RecentVideoEntry>.of(state.entries);
    next[index] = merged;
    state = RecentVideoState(entries: List.unmodifiable(next));
  }

  /// Resolves the return target and pops trailing entries when stepping back
  /// from inside `/player`. Leaving from outside `/player` keeps the stack
  /// intact so the user can step further back once inside the player.
  RecentVideoEntry? consumeReturnTarget({String? currentPlayerBvid}) {
    if (!ref.mounted) return null;
    final active = currentPlayerBvid == null
        ? null
        : extractBvid(currentPlayerBvid);
    final target = state.returnTarget(currentPlayerBvid: active);
    if (target == null) return null;
    if (active != null) {
      final targetIndex = state.entries.lastIndexWhere(
        (e) => e.bvid == target.bvid,
      );
      if (targetIndex >= 0) {
        state = RecentVideoState(
          entries: List.unmodifiable(state.entries.sublist(0, targetIndex + 1)),
        );
      }
    }
    return target;
  }

  void clear() {
    if (!ref.mounted) return;
    state = const RecentVideoState();
  }
}
