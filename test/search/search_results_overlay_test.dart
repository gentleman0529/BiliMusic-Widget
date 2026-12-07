import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bilimusic/app/app_providers.dart';
import 'package:bilimusic/app/shells/shell_page_manager.dart';
import 'package:bilimusic/core/network/api_service.dart';
import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/search_result.dart';
import 'package:bilimusic/domain/music.dart' as music;
import 'package:bilimusic/features/player/logic/player_coordinator.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/domain/up_profile.dart';
import 'package:bilimusic/features/search/search_providers.dart';
import 'package:bilimusic/features/search/ui/search_results_overlay.dart';

/// 只数搜索次数，不碰网络。
class _CountingApiService extends ApiService {
  int searchCalls = 0;

  @override
  Future<SearchResponse> search(String query, {SearchResultType? type}) async {
    searchCalls++;
    return SearchResponse(
      keyword: query,
      results: [
        SearchResult(
          id: '36081646',
          title: '洛天依',
          subtitle: '198.3万粉丝 · 45投稿',
          coverUrl: '',
          type: SearchResultType.author,
          artist: const Artist(mid: 36081646, name: '洛天依'),
        ),
      ],
      hasMore: false,
      page: 1,
      totalResults: 1,
    );
  }
}

class _SearchPlayer implements PlayerCoordinator {
  @override
  music.Music? currentMusic;

  @override
  Future<void> playMusic(music.Music track) async {
    currentMusic = track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VideoResults extends SearchResultsNotifier {
  _VideoResults(this.loading);
  final bool loading;

  @override
  SearchResultsState build() => SearchResultsState(
    query: '测试',
    hasSearched: true,
    results: [
      SearchResult(
        id: 'BVtest',
        title: '测试歌曲',
        subtitle: '测试 UP 主',
        coverUrl: '',
        type: SearchResultType.video,
        artist: const Artist(),
      ),
    ],
    loadingPages: loading ? {'BVtest'} : {},
  );
}

class _PrefetchApi implements ApiService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  final requests = <String, Completer<List<music.Page>>>{};

  @override
  Future<SearchResponse> search(String query, {SearchResultType? type}) async {
    final ids = query == 'old' ? ['a', 'a', 'b', 'c', 'd'] : ['new'];
    return SearchResponse(
      keyword: query,
      results: [
        for (final id in ids)
          SearchResult(
            id: id,
            title: id,
            subtitle: '',
            coverUrl: '',
            type: SearchResultType.video,
            artist: const Artist(),
          ),
      ],
      totalResults: ids.length,
      page: 1,
      hasMore: false,
    );
  }

  @override
  Future<List<music.Page>> getVideoPages(String bvid) =>
      (requests[bvid] = Completer<List<music.Page>>()).future;
}

void main() {
  test('page prefetch is bounded and ignores superseded queries', () async {
    final api = _PrefetchApi();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    final results = container.read(searchResultsProvider.notifier);
    await results.search('old');
    expect(api.requests.keys, ['a', 'b', 'c']);

    await results.search('new');
    for (final request in api.requests.values) {
      request.complete([]);
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(api.requests.keys, ['a', 'b', 'c', 'new']);
    final state = container.read(searchResultsProvider);
    expect(state.pages.keys, ['new']);
    expect(state.loadingPages, isEmpty);
  });

  for (final loading in [true, false]) {
    testWidgets('单击歌曲打开播放详情（分P加载中 $loading）', (tester) async {
      final player = _SearchPlayer();
      final container = ProviderContainer(
        overrides: [
          searchResultsProvider.overrideWith(() => _VideoResults(loading)),
          playerCoordinatorProvider.overrideWithValue(player),
          playlistServiceProvider.overrideWithValue(PlaylistService()),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(ShellPageManager.instance.pop);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SearchResultsOverlay(query: '测试')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('测试歌曲'));
      await tester.pump();

      expect(player.currentMusic?.id, 'BVtest');
      expect(ShellPageManager.instance.currentPage, ShellPage.detail);
    });
  }

  testWidgets('从分P歌单返回时搜索结果页不重新搜索', (tester) async {
    final api = _CountingApiService();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    addTearDown(() {
      // 页面里的 UP 主入口会写这个单例，收尾把栈还原，别串到别的用例
      while (ShellPageManager.instance.canPop) {
        ShellPageManager.instance.pop();
      }
    });

    // 搜索页只发一次请求；结果页重建时应复用这份状态。
    await container.read(searchResultsProvider.notifier).search('洛天依');
    expect(api.searchCalls, 1);

    Widget buildPage() => UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SearchResultsOverlay(query: '洛天依')),
    );

    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();
    expect(api.searchCalls, 1);
    expect(find.text('洛天依'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);

    // 模拟点进分P歌单 / UP 主页：搜索页被销毁，返回时重建。
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    expect(api.searchCalls, 1, reason: '返回结果页只应重建视图，不应再发搜索请求');
    expect(find.text('洛天依'), findsOneWidget);
  });

  testWidgets('点击 UP 主结果进入歌手页', (tester) async {
    final api = _CountingApiService();
    final container = ProviderContainer(
      overrides: [apiServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    addTearDown(() {
      while (ShellPageManager.instance.canPop) {
        ShellPageManager.instance.pop();
      }
    });

    await container.read(searchResultsProvider.notifier).search('洛天依');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SearchResultsOverlay(query: '洛天依')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('洛天依'));
    await tester.pump();

    expect(ShellPageManager.instance.currentPage, ShellPage.artist);

    final up = ShellPageManager.instance.getArgs<UpProfile>('up');
    expect(up, isNotNull);
    expect(up!.mid, 36081646);
    expect(up.name, '洛天依');
  });
}
