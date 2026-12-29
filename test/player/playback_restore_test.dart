import 'dart:async';
import 'dart:io';

import 'package:bilimusic/core/network/api_service.dart';
import 'package:bilimusic/core/network/bili_client.dart';
import 'package:bilimusic/core/storage/database.dart';
import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/play_mode.dart';
import 'package:bilimusic/features/player/logic/audio_effects_service.dart';
import 'package:bilimusic/features/player/logic/audio_handler.dart';
import 'package:bilimusic/features/player/logic/dual_audio_service.dart';
import 'package:bilimusic/features/player/logic/notification_service.dart';
import 'package:bilimusic/features/player/logic/player_coordinator.dart';
import 'package:bilimusic/features/player/models/player_state.dart';
import 'package:bilimusic/features/playlist/playback_bookmarks.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/features/roam/models/roam_style.dart';
import 'package:bilimusic/features/roam/roaming_service.dart';
import 'package:bilimusic/features/settings/settings_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends DualAudioService {
  _Audio() : super(placeholder: true);
  final starts = <(String, Duration)>[];
  int unpauses = 0;
  @override
  bool hasActiveSource = false;
  @override
  Duration get currentPosition => position.value;
  @override
  Duration get currentDuration => duration.value;
  @override
  Duration get currentBufferedPosition => currentPosition;
  @override
  bool get isPlaying => playerState.value is PlayerPlaying;

  @override
  void beginPlayRequest() {}

  @override
  Future<void> playActive(
    String url, {
    Duration startAt = Duration.zero,
  }) async {
    starts.add((url, startAt));
    position.value = startAt;
    hasActiveSource = true;
    setPlayerState(const PlayerPlaying());
  }

  @override
  Future<void> resume() async {
    expect(hasActiveSource, isTrue);
    unpauses++;
    setPlayerState(const PlayerPlaying());
  }

  @override
  Future<void> pause() async => setPlayerState(const PlayerPaused());

  @override
  Future<void> stop() async {
    hasActiveSource = false;
    position.value = Duration.zero;
    setPlayerState(const PlayerIdle());
  }

  @override
  Future<void> seek(Duration value) async {
    expect(hasActiveSource, isTrue);
    position.value = value;
  }
}

class _NoCache implements CacheManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends ApiService {
  _Api() : super(musicCache: _NoCache());
  final requests = <String>[];
  bool fail = false;
  Completer<void>? waitForStream;
  @override
  Future<({String path, String qualityId})> getAudioUrl(
    Music music, {
    String qualityId = '30280',
  }) async {
    requests.add(music.key);
    await waitForStream?.future;
    if (fail) throw StateError('模拟离线');
    return (path: music.key, qualityId: qualityId);
  }
}

class _Roam extends RoamingService {
  _Roam(PlaylistService lists)
    : super(client: BiliClient(), playlistService: lists);
  final requested = Completer<void>();
  final gate = Completer<List<Music>>();
  @override
  Future<List<Music>> fetchBatch({
    required Music seed,
    required RoamStyle style,
    int size = 3,
  }) {
    if (!requested.isCompleted) requested.complete();
    return gate.future;
  }
}

Music _music(int i, {String? id}) => Music(
  id: id ?? 'BV$i',
  cid: '$i',
  title: '曲目 $i',
  artist: const Artist(name: '歌手'),
  album: '',
  coverUrl: '',
  audioUrl: '',
  duration: const Duration(minutes: 4),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(() {
    databaseFactory = databaseFactoryFfi;
  });
  late Directory root;
  late PlaylistService lists;
  late _Api api;
  late _Audio audio;
  late _Roam roam;
  late PlayerCoordinator player;
  late NotificationService notifications;
  final songs = [_music(1), _music(2, id: 'BV1'), _music(3)];
  const offset = Duration(milliseconds: 74321);

  Future<void> open() async {
    lists = PlaylistService();
    api = _Api();
    audio = _Audio();
    notifications = NotificationService();
    player = PlayerCoordinator(
      audioService: audio,
      audioEffectsService: AudioEffectsService(),
      settingsManager: SettingsManager(),
      playlistService: lists,
      notificationService: notifications,
      apiService: api,
      roamingService: roam = _Roam(lists),
    );
    await player.initialize();
  }

  Future<void> waitFor(bool Function() ready) async {
    await Future.doWhile(() async {
      if (ready()) return false;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return true;
    }).timeout(const Duration(seconds: 4));
  }

  Future<void> restart() async {
    await player.dispose();
    await AppDatabase.instance.close();
    await open();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('bilimusic_restore_');
    await databaseFactory.setDatabasesPath(root.path);
    await open();
  });
  tearDown(() async {
    await player.dispose();
    await AppDatabase.instance.close();
    await root.delete(recursive: true);
  });

  test('覆盖后立即恢复底栏和通知，清空后不再从旧进度播放', () async {
    await player.playPlaylist(songs, startWith: songs[1]);
    await player.seek(offset);
    final backup = await lists.exportForBackup();
    await player.playAtIndex(2);
    await player.stop();
    await lists.importFromBackup(backup);
    player.restoreSavedPlayback();
    expect(player.currentMusic?.key, songs[1].key);
    expect(player.position.value, offset);
    expect(player.playerState.value, isA<PlayerPaused>());
    expect(notifications.lastMediaItem?.title, songs[1].title);
    expect(audio.starts, hasLength(2));
    await player.resume();
    expect(audio.starts.last, (songs[1].key, offset));
    await player.stop();
    await lists.clearAllUserData();
    player.restoreSavedPlayback();
    expect(player.currentMusic, isNull);
    expect(lists.bookmarks.current, isNull);
    await player.resume();
    expect(audio.starts, hasLength(3));
  });

  test('划走任务重开：同 BV 的分 P 随队列重排恢复，播放前不取流、不新增历史', () async {
    final id = (await lists.createPlaylist(name: '测试歌单')).id;
    await lists.addSongsToPlaylist(id, songs);
    await player.playPlaylist(songs, playlistId: id);
    await player.playAtIndex(1);
    await lists.moveInPlaylist(1, 2);
    audio.position.value = offset;
    await AudioHandlerConnector(player, lists).onTaskRemoved();
    final history = lists.playHistorySnapshot.map((m) => m.key).toList();
    await restart();

    expect(player.currentIndex, 2);
    expect(player.currentMusic?.key, 'BV1_2');
    expect(player.position.value, offset);
    expect(player.playerState.value, isA<PlayerPaused>());
    expect(notifications.lastMediaItem?.title, '曲目 2');
    expect(notifications.lastPlaybackState?.playing, isFalse);
    expect(api.requests, isEmpty);
    expect(audio.starts, isEmpty);
    expect(lists.playHistorySnapshot.map((m) => m.key), history);
    expect(lists.bookmarks.forPlaylist(id)?.findIn(songs), 1);
    await player.resume();
    expect(audio.starts, [('BV1_2', offset)]);
    await player.pause();
    await player.resume();
    expect(audio.starts, hasLength(1));
    expect(audio.unpauses, 1);
    final advanced = Completer<void>();
    void onHistory() {
      if (lists.playHistorySnapshot.first.key == 'BV1_1') advanced.complete();
    }

    lists.playHistory.addListener(onHistory);
    await player.playNext();
    await advanced.future.timeout(const Duration(seconds: 3));
    lists.playHistory.removeListener(onHistory);
    expect(audio.starts.last, ('BV1_1', Duration.zero));
    expect(lists.bookmarks.forPlaylist(id)?.id, 'BV1');
    expect(lists.bookmarks.forPlaylist(id)?.cid, '1');
  });

  test('歌单与收藏各记各的，漫游后从调整过顺序的歌单接着听', () async {
    final id = (await lists.createPlaylist(name: '列表')).id;
    await lists.addSongsToPlaylist(id, songs);
    await lists.addToFavorites(songs[1]);
    await player.playFromPlaylist(songs[1], playlistId: id);
    await player.seek(offset);
    await player.playFromPlaylist(songs[1], playlistId: 'favorites');
    // 还不到下一次定期保存，离开歌单时也要拿到最新的进度。
    audio.position.value = const Duration(seconds: 12);
    await player.applyRoamPlaylist(
      songs: [_music(7)],
      style: RoamStyle.similar,
      seeds: [_music(7)],
    );
    await restart();
    expect(player.currentMusic?.id, 'BV7');
    expect(lists.bookmarks.forPlaylist('favorites')?.position.inSeconds, 12);
    final saved = lists.bookmarks.forPlaylist(id)!;
    final reordered = [songs[1], songs[2], songs[0]];
    expect(saved.findIn(reordered), 0);
    await player.playPlaylist(reordered, playlistId: id, resumeFrom: saved);
    expect(audio.starts, [('BV1_2', offset)]);
    expect(player.playlist.value.map((m) => m.key), [
      'BV1_2',
      'BV3_3',
      'BV1_1',
    ]);
    await player.playAtIndex(1);
    expect(audio.starts.last, ('BV3_3', Duration.zero));
    await player.playPlaylist(reordered, playlistId: id);
    expect(audio.starts.last, ('BV1_2', Duration.zero));
    await lists.deletePlaylist(id);
    await restart();
    expect(lists.bookmarks.forPlaylist(id), isNull);
  });

  test('没有退出回调也能定期保存，拖动暂停预览不操作空播放器', () async {
    await player.playPlaylist(songs);
    audio.position.value = offset;
    audio.onPositionChanged!(offset);
    // 用同一数据库后续查询等候上面的写入完成，不触发生命周期回调。
    await AppDatabase.instance.kvGet('resume.queue');
    await restart();
    expect(player.position.value, offset);
    await player.seek(const Duration(seconds: 28));
    expect(player.isPlaying, isFalse);
    expect(api.requests, isEmpty);
    player.setPlayMode(PlayMode.loop);
    await player.savePlaybackPosition();
    await restart();
    expect(player.playMode.value, PlayMode.loop);
    await AudioHandlerConnector(player, lists).play();
    expect(audio.starts.single, ('BV1_1', const Duration(seconds: 28)));
  });

  test('无效、损坏、主动清空的断点都不能误播或复活', () async {
    await player.playPlaylist(songs);
    await player.clearPlaylist();
    await lists.addAllToPlaylist(songs);
    await restart();
    expect(player.currentMusic, isNull);
    await AppDatabase.instance.kvSet('resume.queue', '{');
    await restart();
    expect(player.currentMusic, isNull);
    await lists.bookmarks.save(const PlaybackBookmark(id: 'BV1', cid: 'gone'));
    await restart();
    expect(player.currentMusic, isNull);
    await player.resume();
    expect(api.requests, isEmpty);
  });

  test('已删除的曲目不跳到原序号，空 cid 不混淆同一视频的多个分 P', () async {
    const mark = PlaybackBookmark(id: 'BV1', cid: '2');
    expect(mark.findIn([songs[0], songs[2]]), -1);
    expect(mark.findIn([songs[0].copyWith(cid: ''), songs[1]]), 1);
    const legacy = PlaybackBookmark(id: 'BV1', cid: '');
    expect(legacy.findIn(songs), -1);
    expect(legacy.findIn([songs[0].copyWith(cid: ''), songs[1]]), -1);
    expect(legacy.findIn([songs[1]]), 0);
  });

  test('冷启动续播取流失败可原位重试，重复点击与切歌不会串进度', () async {
    await player.playPlaylist(songs);
    await player.seek(offset);
    await restart();
    api.fail = true;
    await player.resume();
    expect(player.playerState.value, isA<PlayerPaused>());
    expect(player.position.value, offset);
    api.fail = false;
    final gate = api.waitForStream = Completer<void>();
    final pending = player.resume();
    await player.resume();
    expect(api.requests, hasLength(2));
    api.waitForStream = null;
    await player.playAtIndex(2);
    gate.complete();
    await pending;
    expect(audio.starts, [('BV3_3', Duration.zero)]);
    await restart();
    expect(player.currentIndex, 2);
    expect(player.position.value, Duration.zero);
  });

  test('旧版只能恢复队列中的最近一首，不倒查其他历史，通知初始化晚也能拿到快照', () async {
    await lists.addAllToPlaylist(songs);
    await lists.addToPlayHistory(songs[1]);
    await restart();
    expect(player.currentIndex, 1);
    expect(player.position.value, Duration.zero);
    expect(api.requests, isEmpty);
    final handler = AudioHandlerConnector(player, lists);
    notifications.initialize(handler);
    expect(handler.mediaItem.value?.title, songs[1].title);
    expect(handler.playbackState.value.playing, isFalse);
    await lists.addToPlayHistory(_music(7));
    await restart();
    expect(player.currentMusic, isNull);
  });

  test('重开后删除暂停的曲目不会自动出声，清掉最后一首则不再恢复', () async {
    await player.playPlaylist(songs);
    await player.seek(offset);
    await restart();
    await player.removeFromPlaylist(songs[0]);
    expect(player.currentMusic?.key, songs[1].key);
    expect(player.position.value, Duration.zero);
    expect(player.playerState.value, isA<PlayerPaused>());
    expect(api.requests, isEmpty);
    await player.removeFromPlaylist(songs[1]);
    await player.removeFromPlaylist(songs[2]);
    expect(api.requests, isEmpty);
    await restart();
    expect(player.currentMusic, isNull);
  });

  test('暂停可取消还在取流的续播，停止后退到后台不覆盖已保存的进度', () async {
    await player.playPlaylist(songs);
    await player.seek(offset);
    await player.stop();
    await player.savePlaybackPosition();
    await restart();
    expect(player.position.value, offset);
    final gate = api.waitForStream = Completer<void>();
    final pending = player.resume();
    await player.pause();
    gate.complete();
    await pending;
    expect(audio.starts, isEmpty);
    expect(player.position.value, offset);
    expect(player.playerState.value, isA<PlayerPaused>());
    await player.resume();
    expect(audio.starts.single, ('BV1_1', offset));
  });

  test('清空队列或移除最后一首均清除系统媒体信息，停止本身不清除', () async {
    await player.playPlaylist(songs);
    expect(notifications.lastMediaItem?.title, songs.first.title);
    await player.stop();
    expect(notifications.lastMediaItem?.title, songs.first.title);
    await player.clearPlaylist();
    expect(notifications.lastMediaItem, isNull);
    expect(notifications.lastPlaybackState?.playing, isFalse);
    expect(notifications.lastPlaybackState?.controls, isEmpty);
    // 模拟来自已停止音源的迟到位置回调。
    audio.onPositionChanged?.call(const Duration(seconds: 5));
    expect(notifications.lastMediaItem, isNull);
    expect(notifications.lastPlaybackState?.updatePosition, Duration.zero);
    await player.playPlaylist([songs.last]);
    expect(notifications.lastMediaItem?.title, songs.last.title);
    await player.removeFromPlaylist(songs.last);
    expect(notifications.lastMediaItem, isNull);
    expect(notifications.lastPlaybackState?.playing, isFalse);
  });

  test('切歌取流时旧曲仍装载，通知栏暂停后不得再播放，进度不串到新曲', () async {
    await player.playPlaylist(songs);
    await player.seek(offset);
    final gate = api.waitForStream = Completer<void>();
    final switching = player.playAtIndex(1);
    expect(audio.hasActiveSource, isTrue);
    expect(api.requests.last, songs[1].key);
    await AudioHandlerConnector(player, lists).pause();
    gate.complete();
    await switching;
    expect(audio.starts, [(songs[0].key, Duration.zero)]);
    expect(player.playerState.value, isA<PlayerPaused>());
    expect(player.currentMusic?.key, songs[1].key);
    expect(player.position.value, Duration.zero);
    await restart();
    expect(player.currentMusic?.key, songs[1].key);
    await player.resume();
    expect(audio.starts.single, (songs[1].key, Duration.zero));
  });

  test('新歌单取流失败，重开能显示并重试选中的歌，不改旧歌单进度', () async {
    final first = (await lists.createPlaylist(name: 'A')).id;
    final second = (await lists.createPlaylist(name: 'B')).id;
    final a = [songs[0], songs[1]], b = [songs[2], _music(4)];
    await lists.addSongsToPlaylist(first, a);
    await lists.addSongsToPlaylist(second, b);
    await player.playPlaylist(a, playlistId: first);
    await player.seek(offset);
    api.fail = true;
    await player.playPlaylist(b, playlistId: second, startWith: b.last);
    expect(player.playerState.value, isA<PlayerPaused>());
    await restart();
    expect(player.playlist.value.map((m) => m.key), b.map((m) => m.key));
    expect(player.currentMusic?.key, b.last.key);
    expect(lists.bookmarks.forPlaylist(first)?.position, offset);
    expect(lists.playHistorySnapshot.map((m) => m.key), [a.first.key]);
    expect(audio.starts, isEmpty);
    await player.resume();
    expect(audio.starts.single, (b.last.key, Duration.zero));
  });

  test('离线取流尚未返回就关闭任务，重开仍显示新歌单实际点选的曲目', () async {
    await player.playPlaylist(songs);
    final selected = _music(5);
    final gate = api.waitForStream = Completer<void>();
    final loading = player.playPlaylist([
      _music(4),
      selected,
    ], startWith: selected);
    await waitFor(() => api.requests.contains(selected.key));
    await restart();
    gate.complete();
    await loading;
    expect(player.playerState.value, isA<PlayerPaused>());
    expect(player.currentMusic?.key, selected.key);
    expect(api.requests, isEmpty);
    expect(lists.playHistorySnapshot.map((m) => m.key), [songs[0].key]);
  });

  test('重开后点上一首：先倒回开头，不 seek 空播放器，再点确实切到上一首', () async {
    await player.playPlaylist(songs, startWith: songs[1]);
    await player.seek(offset);
    await restart();
    final handler = AudioHandlerConnector(player, lists);
    await handler.skipToPrevious();
    await waitFor(() => lists.bookmarks.current?.position == Duration.zero);
    expect(audio.starts, isEmpty);
    expect(player.currentIndex, 1);
    expect(player.position.value, Duration.zero);
    expect(lists.bookmarks.current?.position, Duration.zero);
    await handler.skipToPrevious();
    await waitFor(() => lists.playHistorySnapshot.first.key == songs[0].key);
    expect(audio.starts.single, (songs[0].key, Duration.zero));
  });

  test('随机模式重开后按上一首，按已播放历史回退，不虚构前驱', () async {
    await player.playPlaylist(songs);
    player.setPlayMode(PlayMode.shuffle);
    await player.playAtIndex(1);
    await player.seek(offset);
    await restart();
    expect(player.playMode.value, PlayMode.shuffle);
    await AudioHandlerConnector(player, lists).skipToPrevious();
    await waitFor(() => lists.playHistorySnapshot.first.key == songs.first.key);
    expect(audio.starts.single, (songs.first.key, Duration.zero));
  });

  test('漫游推荐延迟返回，正常歌单及其持久化队列不被追加', () async {
    await player.applyRoamPlaylist(
      songs: songs,
      style: RoamStyle.similar,
      seeds: [songs.first],
    );
    await player.playAtIndex(2);
    await roam.requested.future.timeout(const Duration(seconds: 3));
    final normal = [_music(8), _music(9)];
    await player.playPlaylist(normal, startWith: normal[1]);
    roam.gate.complete([_music(11)]);
    await pumpEventQueue();
    expect(player.isRoaming, isFalse);
    expect(player.playlist.value.map((m) => m.key), normal.map((m) => m.key));
    await restart();
    expect(player.playlist.value.map((m) => m.key), normal.map((m) => m.key));
    expect(player.currentMusic?.key, normal[1].key);
  });

  for (final mode in PlayMode.values) {
    test('下一首播放：从当前曲目前移到队尾，实际下一首与界面一致（${mode.name}）', () async {
      await player.playPlaylist(songs, startWith: songs.last);
      player.setPlayMode(mode);
      await player.playNextFromIndex(songs.first);
      expect(player.currentMusic?.key, songs.last.key);
      expect(player.playlist.value.map((m) => m.key), [
        songs[1].key,
        songs[2].key,
        songs[0].key,
      ]);
      expect(audio.starts, [(songs.last.key, Duration.zero)]);
      final next = lists.getNextIndex(mode);
      expect(next, 2);
      expect(lists.getNextIndex(mode), next);
      await AudioHandlerConnector(player, lists).skipToNext();
      await waitFor(
        () => lists.playHistorySnapshot.first.key == songs.first.key,
      );
      expect(player.currentMusic?.key, songs.first.key);
      expect(audio.starts.last, (songs.first.key, Duration.zero));
      expect(player.playMode.value, mode);
    });
  }

  test('临时插播只更新底栏，不覆盖歌单断点，回到歌单能接着听', () async {
    final id = (await lists.createPlaylist(name: '仅两首')).id;
    await lists.addSongsToPlaylist(id, songs.take(2).toList());
    await player.playPlaylist(songs.take(2).toList(), playlistId: id);
    await player.seek(offset);
    await player.playNextFromIndex(songs[2]);
    await player.playAtIndex(1);
    await player.seek(const Duration(seconds: 9));
    await restart();
    expect(player.currentMusic?.key, songs[2].key);
    final saved = lists.bookmarks.forPlaylist(id)!;
    expect(saved.position, offset);
    expect(saved.findIn(songs), 0);
    await player.playPlaylist(
      songs.take(2).toList(),
      playlistId: id,
      resumeFrom: saved,
    );
    expect(audio.starts.single, ('BV1_1', offset));
    await player.pause();
    await player.playPlaylist(
      songs.take(2).toList(),
      playlistId: id,
      resumeFrom: saved,
    );
    expect(audio.starts, hasLength(1));
    expect(audio.unpauses, 1);
  });
}
