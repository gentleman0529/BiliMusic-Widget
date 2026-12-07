import 'package:bilimusic/domain/play_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/playlist.dart';
import 'package:bilimusic/features/playlist/widgets/playlist_hero.dart';

void main() {
  testWidgets('模式按钮显示实时状态，切换时不触发播放全部', (tester) async {
    final playlist = Playlist(
      id: 'p',
      name: '歌单',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final music = Music(
      id: 'BV1',
      cid: '1',
      title: '歌',
      artist: const Artist(name: '人'),
      album: '',
      coverUrl: '',
      audioUrl: '',
    );
    var mode = PlayMode.sequential;
    var starts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, update) => PlaylistHero(
              playlist: playlist,
              isLandscape: false,
              songs: [music],
              playMode: mode,
              onPlayAll: () => starts++,
              onTogglePlayMode: () => update(
                () => mode = mode == PlayMode.shuffle
                    ? PlayMode.sequential
                    : PlayMode.shuffle,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('列表循环'));
    await tester.pumpAndSettle();
    expect(find.text('随机播放'), findsOneWidget);
    expect(starts, 0);
    await tester.tap(find.text('随机播放'));
    await tester.pumpAndSettle();
    expect(find.text('列表循环'), findsOneWidget);
    expect(starts, 0);
    await tester.tap(find.text('播放全部'));
    expect(starts, 1);
  });

  testWidgets('歌单更多菜单包含「离线缓存全部」并触发回调', (tester) async {
    var triggered = false;
    final music = Music(
      id: 'BV1xx411c7mD',
      cid: '12345',
      title: '晴天',
      artist: const Artist(name: '周杰伦'),
      album: '',
      coverUrl: '',
      audioUrl: '',
    );
    final playlist = Playlist(
      id: 'playlist_1',
      name: '测试歌单',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlaylistHero(
              playlist: playlist,
              songs: [music],
              isLandscape: false,
              onOfflineCacheAll: () => triggered = true,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();

    expect(find.text('离线缓存全部'), findsOneWidget);

    await tester.tap(find.text('离线缓存全部'));
    await tester.pumpAndSettle();

    expect(triggered, isTrue);
  });

  testWidgets('歌单头：封面是独立 Hero，竖屏 176 / 横屏 196', (tester) async {
    final playlist = Playlist(
      id: 'playlist_cover',
      name: '夜路耳机',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

    Future<void> pumpHero({required bool isLandscape}) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PlaylistHero(playlist: playlist, isLandscape: isLandscape),
            ),
          ),
        ),
      );
    }

    await pumpHero(isLandscape: false);

    final hero = tester.widget<Hero>(find.byType(Hero));
    expect(hero.tag, 'playlist_cover_playlist_cover');
    expect(tester.getSize(find.byType(Hero)), const Size(176, 176));
    expect(find.text('PLAYLIST'), findsOneWidget);
    expect(find.text('夜路耳机'), findsOneWidget);
    expect(find.text('播放全部'), findsOneWidget);
    expect(find.text('列表循环'), findsOneWidget);
    expect(find.byTooltip('收藏'), findsOneWidget);

    await pumpHero(isLandscape: true);

    expect(tester.getSize(find.byType(Hero)), const Size(196, 196));
  });
}
