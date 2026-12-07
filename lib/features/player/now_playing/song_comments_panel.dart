import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:bilimusic/app/app_providers.dart';
import 'package:bilimusic/domain/bili_comment.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/shared/ui/overlay/bm_sheet.dart';
import 'package:bilimusic/shared/utils/dialog_helpers.dart';

Future<void> showSongComments(BuildContext context, Music music) async {
  await showBmSheet<void>(
    context: context,
    builder: (_) => BmSheet(child: SongCommentsPanel(music: music)),
  );
}

SheetAction songCommentsAction(BuildContext context, Music music) =>
    SheetAction(
      icon: Icons.chat_bubble_outline_rounded,
      label: '评论',
      onTap: () => showSongComments(context, music),
    );

class SongCommentsPanel extends ConsumerStatefulWidget {
  const SongCommentsPanel({super.key, required this.music});

  final Music music;

  @override
  ConsumerState<SongCommentsPanel> createState() => _SongCommentsPanelState();
}

class _SongCommentsPanelState extends ConsumerState<SongCommentsPanel> {
  final _comments = <String, BiliComment>{};
  String? _nextOffset;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.music.id.isNotEmpty) _loadNext();
  }

  Future<void> _loadNext() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final offset = _nextOffset;
    try {
      final page = await ref
          .read(apiServiceProvider)
          .getVideoComments(widget.music.id, offset: offset ?? '');
      if (!mounted) return;
      setState(() {
        for (final comment in page.comments) {
          _comments.putIfAbsent(comment.id, () => comment);
        }
        _nextOffset = page.nextOffset == offset ? null : page.nextOffset;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final comments = _comments.values.toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.68,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('B 站评论', style: theme.textTheme.titleLarge),
                    Text(
                      widget.music.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '关闭评论',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const Divider(height: 20),
          Expanded(
            child: comments.isEmpty && _nextOffset == null
                ? Center(child: _emptyContent())
                : ListView.separated(
                    itemCount: comments.length + 1,
                    separatorBuilder: (_, _) => const Divider(height: 20),
                    itemBuilder: (context, index) {
                      if (index == comments.length) return _listFooter();
                      final comment = comments[index];
                      final timestamp = comment.createdAt;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    comment.author.isEmpty
                                        ? 'B 站用户'
                                        : comment.author,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                                if (timestamp != null)
                                  Text(
                                    MaterialLocalizations.of(context)
                                        .formatShortDate(timestamp),
                                    style: theme.textTheme.bodySmall,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SelectableText(comment.message),
                            if (comment.likes > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  '点赞 ${comment.likes}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _emptyContent() {
    if (widget.music.id.isEmpty) return const Text('这首歌没有对应的 B 站投稿');
    if (_loading || _failed) return _listFooter();
    return const Text('暂无评论');
  }

  Widget _listFooter() {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(12),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (_failed) {
      return TextButton(onPressed: _loadNext, child: const Text('评论加载失败，点击重试'));
    }
    if (_nextOffset == null) return const SizedBox.shrink();
    return TextButton(onPressed: _loadNext, child: const Text('加载更多评论'));
  }
}
