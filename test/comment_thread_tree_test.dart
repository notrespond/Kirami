import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/comment_thread_tree.dart';
import 'package:flutter_test/flutter_test.dart';

CommentItem _reply({
  required int rpid,
  required int parent,
  required String uname,
  required String message,
  int root = 100,
}) => CommentItem(
  rpid: rpid,
  root: root,
  parent: parent,
  mid: rpid * 10,
  uname: uname,
  avatarUrl: '',
  message: message,
  emotes: const [],
  pictures: const [],
  likeCount: 0,
  replyCount: 0,
  createdAt: DateTime(2026, 12, 7),
  previewReplies: const [],
);

void main() {
  group('buildCommentThreadTree', () {
    test('keeps direct root replies at level 1', () {
      final replies = [
        _reply(rpid: 1, parent: 100, uname: '甲', message: '第一条直接回复'),
        _reply(rpid: 2, parent: 0, uname: '乙', message: '第二条直接回复'),
      ];

      final tree = buildCommentThreadTree(replies, rootRpid: 100);
      expect(tree, hasLength(2));
      expect(tree[0].comment.rpid, 1);
      expect(tree[0].children, isEmpty);
      expect(tree[1].comment.rpid, 2);
      expect(tree[1].children, isEmpty);
    });

    test('nests replies targeting a level-1 sub-reply via parent or @mention', () {
      final replies = [
        _reply(rpid: 1, parent: 100, uname: '墨雲醬', message: '这俩不能碰'),
        _reply(rpid: 2, parent: 100, uname: '路人B', message: '附议'),
        _reply(
          rpid: 3,
          parent: 1,
          uname: '甩尸已注销',
          message: '回复 @墨雲醬 :镜座好像讲过',
        ),
        _reply(
          rpid: 4,
          parent: 100, // parent points to root, but text starts with 回复 @路人B :
          uname: '用户C',
          message: '回复 @路人B :确实',
        ),
      ];

      final tree = buildCommentThreadTree(replies, rootRpid: 100);
      expect(tree, hasLength(2));
      expect(tree[0].comment.rpid, 1);
      expect(tree[0].children.map((c) => c.rpid), [3]);
      expect(tree[1].comment.rpid, 2);
      expect(tree[1].children.map((c) => c.rpid), [4]);
    });

    test('caps multi-hop mutual replies strictly at depth 2 and prevents infinite indent', () {
      final replies = [
        _reply(rpid: 10, parent: 100, uname: 'Alice', message: 'level 1'),
        _reply(rpid: 11, parent: 10, uname: 'Bob', message: '回复 @Alice : level 2'),
        _reply(rpid: 12, parent: 11, uname: 'Carol', message: '回复 @Bob : still level 2'),
        _reply(rpid: 13, parent: 12, uname: 'Alice', message: '回复 @Carol : flat under Alice'),
        _reply(rpid: 20, parent: 100, uname: 'Dave', message: 'another level 1'),
      ];

      final tree = buildCommentThreadTree(replies, rootRpid: 100);
      expect(tree, hasLength(2));
      expect(tree[0].comment.rpid, 10);
      expect(tree[0].children.map((c) => c.rpid), [11, 12, 13]);
      expect(tree[1].comment.rpid, 20);
      expect(tree[1].children, isEmpty);
    });

    test('does not mis-nest level-1 reply mentioning root author when root author replies later', () {
      final replies = [
        _reply(rpid: 11, parent: 100, uname: '回复甲', message: '回复 @视频作者 : 先看 00:10'),
        _reply(rpid: 12, parent: 11, uname: '视频作者', message: '回复 @回复甲 : 感谢补充'),
      ];

      final tree = buildCommentThreadTree(replies, rootRpid: 100);
      expect(tree, hasLength(1));
      expect(tree[0].comment.rpid, 11);
      expect(tree[0].children.map((c) => c.rpid), [12]);
    });
  });
}
