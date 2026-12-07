import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bilimusic/app/app_providers.dart';
import 'package:bilimusic/core/network/api_service.dart';
import 'package:bilimusic/core/network/av_bv.dart';
import 'package:bilimusic/core/network/bili_client.dart';
import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/bili_comment.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/features/player/now_playing/song_comments_panel.dart';

class _NoCache implements CacheManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CommentsClient extends BiliClient {
  final offsets = <String>[];

  @override
  Future<dynamic> get(
    String path, {
    Map<String, Object?>? query,
    bool signed = false,
    Map<String, String>? headers,
    Duration? timeout,
    String? baseUrl,
    bool retry = true,
  }) async {
    expect(path, '/x/v2/reply/wbi/main');
    expect(signed, isTrue);
    expect(query?['type'], 1);
    expect(query?['oid'], 170001);
    final pagination = query?['pagination_str'] as String;
    offsets.add(pagination);
    final secondPage = offsets.length == 2;
    final comment = <String, dynamic>{
      'rpid_str': secondPage ? '2' : '1',
      'member': {'uname': '听众'},
      'content': {'message': secondPage ? '后续一条' : '第一条评论'},
      'like': 8,
    };
    return <String, dynamic>{
      'top_replies': secondPage ? [] : [comment],
      'replies': [comment],
      'cursor': {
        'is_end': secondPage,
        'pagination_reply': {'next_offset': secondPage ? '' : 'page-2'},
      },
    };
  }
}

void main() {
  test('Bilibili video identifiers resolve to the posting ID', () {
    expect(av2bv(170001), 'BV17x411w7KC');
    expect(bv2av('BV17x411w7KC'), 170001);
    expect(bv2av('BV1000000000'), isNull);
  });

  testWidgets(
    'reads comments, deduplicates pinned comments and loads next page',
    (tester) async {
      final client = _CommentsClient();
      addTearDown(client.close);
      final api = ApiService(client: client, musicCache: _NoCache());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiServiceProvider.overrideWithValue(api)],
          child: MaterialApp(
            home: Scaffold(
              body: SongCommentsPanel(
                music: Music(
                  id: 'BV17x411w7KC',
                  title: '测试曲目',
                  artist: const Artist(),
                  album: '',
                  coverUrl: '',
                  audioUrl: '',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('B 站评论'), findsOneWidget);
      expect(find.text('第一条评论'), findsOneWidget);
      expect(find.text('点赞 8'), findsOneWidget);
      await tester.tap(find.text('加载更多评论'));
      await tester.pumpAndSettle();
      expect(find.text('后续一条'), findsOneWidget);
      expect(find.text('加载更多评论'), findsNothing);
      expect(client.offsets, ['{"offset":""}', '{"offset":"page-2"}']);
    },
  );

  test('empty replies have no next page', () {
    final page = BiliCommentPage.fromJson({
      'replies': null,
      'cursor': {'is_end': true},
    });
    expect(page.comments, isEmpty);
    expect(page.nextOffset, isNull);
  });
}
