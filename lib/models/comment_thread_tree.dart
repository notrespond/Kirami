import '../core/content/bili_emote_parser.dart';
import 'comment_item.dart';

/// One level-1 reply branch in a comment thread and its flattened level-2
/// descendant replies (capped at depth 2 to preserve desktop/mobile readability).
class CommentThreadBranch {
  const CommentThreadBranch({
    required this.comment,
    this.children = const [],
  });

  final CommentItem comment;
  final List<CommentItem> children;
}

/// Groups a flat Bilibili sub-reply list into a 2-level thread tree in O(n)
/// time. Direct replies to `rootRpid` (or unknown parents) form level-1
/// branches; replies targeting a loaded sub-reply (via `parent` ID or leading
/// `回复 @昵称` text) attach under that level-1 branch's ancestor, keeping the
/// maximum visual depth strictly capped at 2 levels.
List<CommentThreadBranch> buildCommentThreadTree(
  List<CommentItem> replies, {
  required int rootRpid,
}) {
  if (replies.isEmpty) return const [];

  final items = <CommentItem>[];
  final byRpid = <int, CommentItem>{};

  for (final reply in replies) {
    if (reply.rpid != 0 && byRpid.containsKey(reply.rpid)) continue;
    items.add(reply);
    if (reply.rpid != 0) {
      byRpid[reply.rpid] = reply;
    }
  }

  // Pass 1: assign collision-free node keys and resolve direct parents.
  // Name matching strictly checks *earlier* sub-replies (`seenNames`) so a
  // comment cannot falsely attach to a homonymous/root author replying later.
  final directParent = <int, int>{};
  final seenNames = <String, int>{};
  final nodeKeys = <int>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final key = item.rpid != 0 ? item.rpid : -(i + 1);
    nodeKeys.add(key);
    int? resolvedParent;
    if (item.parent > 0 &&
        item.parent != rootRpid &&
        item.parent != item.rpid &&
        byRpid.containsKey(item.parent)) {
      resolvedParent = item.parent;
    } else {
      final match = BiliEmoteParser.replyPrefixPattern.firstMatch(item.message);
      final targetName = match?.group(1)?.trim();
      if (targetName != null && targetName.isNotEmpty) {
        final candidateRpid = seenNames[targetName];
        if (candidateRpid != null &&
            candidateRpid != item.rpid &&
            candidateRpid != rootRpid) {
          resolvedParent = candidateRpid;
        }
      }
    }
    if (resolvedParent != null) {
      directParent[key] = resolvedParent;
    }
    if (item.uname.isNotEmpty && item.rpid != 0) {
      seenNames[item.uname] = item.rpid;
    }
  }

  // Pass 2: walk to level-1 ancestor (with cycle guard) and group children.
  final rootAncestor = <int, int>{};
  int resolveBranchRoot(int key) {
    final cached = rootAncestor[key];
    if (cached != null) return cached;
    var cursor = key;
    final visited = <int>{cursor};
    while (directParent.containsKey(cursor)) {
      final next = directParent[cursor]!;
      if (!visited.add(next)) break;
      cursor = next;
    }
    for (final node in visited) {
      rootAncestor[node] = cursor;
    }
    return cursor;
  }

  final branchOrder = <int>[];
  final level1Comments = <int, CommentItem>{};
  final branchChildren = <int, List<CommentItem>>{};

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final key = nodeKeys[i];
    final branchRoot = resolveBranchRoot(key);
    if (branchRoot == key && !directParent.containsKey(key)) {
      branchOrder.add(key);
      level1Comments[key] = item;
      branchChildren.putIfAbsent(key, () => <CommentItem>[]);
    } else {
      if (!level1Comments.containsKey(branchRoot)) {
        final rootItem = byRpid[branchRoot];
        if (rootItem != null) {
          branchOrder.add(branchRoot);
          level1Comments[branchRoot] = rootItem;
          branchChildren.putIfAbsent(branchRoot, () => <CommentItem>[]);
        } else {
          branchOrder.add(key);
          level1Comments[key] = item;
          branchChildren.putIfAbsent(key, () => <CommentItem>[]);
          continue;
        }
      }
      branchChildren[branchRoot]!.add(item);
    }
  }

  return [
    for (final rootId in branchOrder)
      CommentThreadBranch(
        comment: level1Comments[rootId]!,
        children: List.unmodifiable(branchChildren[rootId] ?? const []),
      ),
  ];
}
