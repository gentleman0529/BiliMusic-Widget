import 'dart:io';

import 'package:bilimusic/app/app_providers.dart';
import 'package:bilimusic/app/shells/portrait_shell.dart';
import 'package:bilimusic/app/shells/shell_page_manager.dart';
import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/features/player/logic/dual_audio_service.dart';
import 'package:bilimusic/features/player/logic/player_coordinator.dart';
import 'package:bilimusic/features/player/models/player_state.dart';
import 'package:bilimusic/features/player/widgets/mini_player_bar.dart';
import 'package:bilimusic/features/playlist/playback_bookmarks.dart';
import 'package:bilimusic/features/playlist/playlist_page.dart';
import 'package:bilimusic/features/playlist/playlist_providers.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/features/playlist/widgets/playlist_song_list.dart';
import 'package:bilimusic/shared/theme/theme_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Bookmarks extends PlaybackBookmarks {
  _Bookmarks(this.mark);
  final PlaybackBookmark? mark;

  @override
  PlaybackBookmark? get current => mark;

  @override
  PlaybackBookmark? forPlaylist(String? id) => id == 'favorites' ? mark : null;
}

class _Lists extends PlaylistService {
  _Lists(this.songs, PlaybackBookmark? mark) : _bookmarks = _Bookmarks(mark);
  final List<Music> songs;
  final PlaybackBookmarks _bookmarks;
  @override
  PlaybackBookmarks get bookmarks => _bookmarks;

  @override
  Future<void> initialize() async {}
  @override
  List<Music> get favoritesSnapshot => songs;
}

class _Player implements PlayerCoordinator {
  int resumes = 0;
  bool fail = false;
  bool sameSource = false;

  @override
  bool usesPlaylist(List<Music> songs, {String? playlistId}) => sameSource;

  final calls = <(String?, int?, Duration?)>[];

  @override
  Future<void> resume() async => resumes++;

  @override
  Future<void> playPlaylist(
    List<Music> songs, {
    String? playlistId,
    PlaybackBookmark? resumeFrom,
    Music? startWith,
    VoidCallback? onFailure,
  }) async {
    if (fail) onFailure?.call();
    calls.add((
      playlistId,
      startWith == null ? resumeFrom?.findIn(songs) : songs.indexOf(startWith),
      resumeFrom?.position,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final songs = List.generate(
    80,
    (i) => Music(
      id: 'BV$i',
      cid: '$i',
      title: '曲目 ${i + 1}',
      artist: const Artist(name: '测试歌手'),
      album: '',
      coverUrl: '',
      audioUrl: '',
      duration: const Duration(minutes: 3),
    ),
  );
  const mark = PlaybackBookmark(
    id: 'BV37',
    cid: '37',
    position: Duration(seconds: 74),
    playlistId: 'favorites',
  );
  late _Player player;

  Future<void> pumpPage(
    WidgetTester tester, {
    bool landscape = false,
    bool deleted = false,
    bool movedToEnd = false,
    bool playing = false,
    int currentTrack = 37,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = landscape
        ? const Size(780, 400)
        : const Size(390, 844);
    addTearDown(tester.view.reset);
    player = _Player();
    final tracks = List.of(songs);
    if (deleted) tracks.removeAt(37);
    if (movedToEnd) tracks.add(tracks.removeAt(37));
    final audio = DualAudioService(placeholder: true)
      ..restorePaused(mark.position, songs[37].duration!);
    if (playing) audio.setPlayerState(const PlayerPlaying());
    final manager = ShellPageManager.instance
      ..goToPlaylist(playlistId: 'favorites');
    addTearDown(manager.pop);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistServiceProvider.overrideWithValue(_Lists(tracks, mark)),
          playerCoordinatorProvider.overrideWithValue(player),
          dualAudioServiceProvider.overrideWithValue(audio),
          currentMusicProvider.overrideWithValue(songs[currentTrack]),
        ],
        child: MaterialApp(
          theme: ThemeRegistry.defaultTheme.light(),
          home: landscape
              ? const PlaylistPage(playlistId: 'favorites')
              : PortraitShell(
                  currentPage: ShellPage.playlist,
                  pageManager: manager,
                  isPcPlatform: false,
                  onPlayList: () {},
                ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  for (final action in ['播放全部', '继续播放', '曲目 2']) {
    testWidgets('歌单 $action 取流失败有提示，留在当前页面', (tester) async {
      await pumpPage(tester);
      player.fail = true;
      await tester.tap(find.text(action));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('暂时无法播放，请检查网络后重试'), findsOneWidget);
      expect(ShellPageManager.instance.currentPage, ShellPage.playlist);
      if (action == '曲目 2') {
        expect(player.calls.single.$2, 1);
      } else {
        expect(player.calls.single.$2, action == '继续播放' ? 37 : null);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('重开歌单：底栏直接续播，歌单续播与播放全部分别发出不同请求', (tester) async {
    await pumpPage(tester);
    expect(find.text('上次听到 · 第 38 首 · 01:14'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MiniPlayerBar),
        matching: find.text('曲目 38'),
      ),
      findsOneWidget,
    );
    expect(player.calls, isEmpty);
    expect(player.resumes, 0);
    await tester.tap(find.byTooltip('播放'));
    expect(player.resumes, 1);
    await tester.tap(find.text('继续播放'));
    await tester.tap(find.text('播放全部'));
    expect(player.calls, [
      ('favorites', 37, mark.position),
      ('favorites', null, null),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击普通曲目的播放入口，将显示的整张歌单和选中曲目交给播放器', (tester) async {
    await pumpPage(tester);
    final row = find.byWidgetPredicate(
      (w) => w is PlaylistTrackRow && w.index == 0,
    );
    await tester.ensureVisible(row);
    await tester.tap(find.descendant(of: row, matching: find.text('01')));
    expect(player.calls, [('favorites', 0, null)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击跨歌单同一首的详情入口，仍接管当前所看的歌单', (tester) async {
    await pumpPage(tester, playing: true, currentTrack: 0, landscape: true);
    final row = find.byWidgetPredicate(
      (w) => w is PlaylistTrackRow && w.index == 0,
    );
    await tester.ensureVisible(row);
    await tester.tap(find.descendant(of: row, matching: find.text('曲目 1')));
    await tester.pump();
    expect(ShellPageManager.instance.currentPage, ShellPage.detail);
    ShellPageManager.instance.pop();
    expect(player.calls, [('favorites', 0, null)]);
    expect(tester.takeException(), isNull);
  });

  for (final landscape in [false, true]) {
    testWidgets('${landscape ? "横屏" : "竖屏"}定位到第 38 首，未构建的长列表行可见，且不改变播放', (
      tester,
    ) async {
      await pumpPage(tester, landscape: landscape);
      final row = find.byWidgetPredicate(
        (widget) => widget is PlaylistTrackRow && widget.index == 37,
      );
      expect(row, findsNothing);
      await tester.tap(find.byTooltip('定位到第 38 首'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(row.hitTestable(), findsOneWidget);
      final bookmark = find.descendant(
        of: row,
        matching: find.byIcon(Icons.bookmark_rounded),
      );
      expect(bookmark, findsOneWidget);
      expect(player.calls, isEmpty);
      expect(player.resumes, 0);
      await tester.tap(bookmark);
      expect(player.calls, [('favorites', 37, mark.position)]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('移除已记录的歌曲后隐藏入口，保留播放全部和底栏', (tester) async {
    await pumpPage(tester, deleted: true);
    expect(find.text('继续播放'), findsNothing);
    expect(find.text('播放全部'), findsOneWidget);
    expect(find.byType(MiniPlayerBar), findsOneWidget);
  });

  testWidgets('重排到末尾时显示新序号，定位后末行在悬浮底栏上方', (tester) async {
    await pumpPage(tester, movedToEnd: true);
    expect(find.text('上次听到 · 第 80 首 · 01:14'), findsOneWidget);
    await tester.tap(find.byTooltip('定位到第 80 首'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final row = find.byWidgetPredicate(
      (w) => w is PlaylistTrackRow && w.index == 79 && w.bookmarked,
    );
    expect(row.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(row).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(MiniPlayerBar)).dy),
    );
    expect(player.calls, isEmpty);
    expect(player.resumes, 0);
  });

  testWidgets('已经在播时只有定位入口，点定位不发起第二次播放', (tester) async {
    await pumpPage(tester, playing: true);
    expect(find.text('正在播放 · 第 38 首'), findsOneWidget);
    expect(find.text('继续播放'), findsNothing);
    await tester.tap(find.text('定位'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final row = find.byWidgetPredicate(
      (w) => w is PlaylistTrackRow && w.index == 37 && w.isPlaying,
    );
    expect(row.hitTestable(), findsOneWidget);
    expect(player.calls, isEmpty);
    expect(player.resumes, 0);
  });
}
