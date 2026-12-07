/// B 站投稿的公开评论。
class BiliComment {
  const BiliComment({
    required this.id,
    required this.author,
    required this.message,
    required this.likes,
    required this.createdAt,
  });

  factory BiliComment.fromJson(Map<String, dynamic> json) {
    final member = json['member'];
    final content = json['content'];
    final seconds = json['ctime'];
    return BiliComment(
      id: (json['rpid_str'] ?? json['rpid'] ?? '').toString(),
      author: member is Map ? member['uname']?.toString() ?? '' : '',
      message: content is Map ? content['message']?.toString() ?? '' : '',
      likes: int.tryParse(json['like'].toString()) ?? 0,
      createdAt: seconds is int && seconds > 0
          ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
          : null,
    );
  }

  final String id;
  final String author;
  final String message;
  final int likes;
  final DateTime? createdAt;
}

class BiliCommentPage {
  const BiliCommentPage(this.comments, this.nextOffset);

  factory BiliCommentPage.fromJson(Map<String, dynamic> json) {
    final comments = <String, BiliComment>{};
    // 热门评论列表可能重复返回置顶条目。
    for (final value in [json['top_replies'], json['replies']]) {
      if (value is! List) continue;
      for (final row in value.whereType<Map<String, dynamic>>()) {
        final comment = BiliComment.fromJson(row);
        if (comment.id.isEmpty || comment.message.trim().isEmpty) continue;
        comments.putIfAbsent(comment.id, () => comment);
      }
    }
    final cursor = json['cursor'];
    final pagination = cursor is Map ? cursor['pagination_reply'] : null;
    final next = pagination is Map ? pagination['next_offset'] : null;
    return BiliCommentPage(
      comments.values.toList(),
      cursor is Map &&
              cursor['is_end'] != true &&
              next is String &&
              next.isNotEmpty
          ? next
          : null,
    );
  }

  final List<BiliComment> comments;
  final String? nextOffset;
}
