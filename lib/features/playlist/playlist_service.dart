import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'package:bilimusic/core/storage/database.dart';
import 'package:bilimusic/domain/play_mode.dart';

import 'playback_bookmarks.dart';
import 'library_backup.dart';

import 'package:bilimusic/core/storage/import_journal.dart';

import 'shuffle_session.dart';

import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/playlist.dart';
import 'package:bilimusic/domain/playlist_tag.dart';

/// 唯一一份播放列表数据层。
///
/// 之前由 `playlist_service.dart` 和 `playlist_repository.dart` 各自维护一份 SharedPreferences
/// 镜像，两边互不感知、可能漂移。合并后这里同时承担：
///
/// - 当前播放队列（被 PlayerCoordinator 写入）
/// - 收藏列表 + 播放历史（被 UI + 协调器写入）
/// - 用户歌单元数据 + 歌曲列表（被 FavSyncManager / UI 写入）
/// - 自定义标签
///
/// 底层是 `AppDatabase`（`playlist.db`）。每次写操作落盘后立刻重新加载该集合的内存镜像
/// 并触发 `ValueNotifier`，所以监听者（PlayerCoordinator 的 listeners / UI 重建）拿到
/// 的永远是数据库的当前状态，没有第二个持有者会漂移。
class PlaylistService {
  static const int _maxHistorySize = 150; // 改为150条方便音乐画像构建

  final bookmarks = PlaybackBookmarks();
  final ValueNotifier<List<Music>> _currentPlaylist = ValueNotifier([]);
  final ValueNotifier<int?> _currentIndex = ValueNotifier(null);
  final ValueNotifier<List<Music>> _playHistory = ValueNotifier([]);
  final ValueNotifier<List<Music>> _favorites = ValueNotifier([]);
  final ValueNotifier<List<Playlist>> _userPlaylists = ValueNotifier([]);
  final ValueNotifier<List<PlaylistTag>> _allTags = ValueNotifier([]);
  final ValueNotifier<Playlist?> _currentPlaylistDetail = ValueNotifier(null);

  Database? _db;
  List<PlaylistTag> _defaultTagsCache = const [];
  Future<void>? _initFuture;

  /// 当前队列追加操作的串行链。
  ///
  /// 防止异步流程并发调用时竞态。
  /// PS: 写异步写的属于是。
  Future<void> _addQueue = Future<void>.value();
  Future<void> _favoriteWrites = Future<void>.value();

  PlaylistService({this._migrateLegacyData});

  final Future<void> Function()? _migrateLegacyData;

  Database get _dbChecked {
    final db = _db;
    if (db == null) {
      throw StateError('PlaylistService not initialized');
    }
    return db;
  }

  Future<void> initialize() {
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    _db = await AppDatabase.instance.database;
    try {
      await _migrateLegacyData?.call();
    } catch (error) {
      debugPrint('[PlaylistService] Failed to import legacy lists: $error');
    }
    _defaultTagsCache = DefaultPlaylistTags.allTags;
    await _loadAll();
  }

  Future<void> _loadAll() async {
    await _loadCurrentPlaylist();
    await _loadPlayHistory();
    await _loadFavorites();
    await _loadUserPlaylists();
    await _loadCustomTags();
    await bookmarks.load(
      _dbChecked,
      _currentPlaylist.value,
      _playHistory.value,
    );
    final index = bookmarks.current?.findIn(_currentPlaylist.value);
    _currentIndex.value = index != null && index >= 0 ? index : null;
  }

  // ==================== cid backfill ====================

  /// 先从网络补齐元数据，再进行短事务，避免锁住播放队列和收藏写入。
  Future<void> backfillMissingCids({
    required Future<Music> Function(Music) ensureCid,
  }) async {
    final requests = <String, Future<Music>>{};
    Future<Music> resolve(Music track) =>
        requests.putIfAbsent(track.id, () => ensureCid(track));
    final queue = await _resolveMissingCids(_currentPlaylist.value, resolve);
    await _writeResolvedCids('current_track', queue, _loadCurrentPlaylist);
    final history = await _resolveMissingCids(_playHistory.value, resolve);
    await _writeResolvedCids('play_history', history, _loadPlayHistory);
    await _backfillFavorites(resolve);
  }

  Future<List<Music>> _resolveMissingCids(
    List<Music> snapshot,
    Future<Music> Function(Music) resolve,
  ) async {
    final resolved = <Music>[];
    for (final track in snapshot) {
      if (track.cid.isNotEmpty || track.id.isEmpty) continue;
      try {
        final updated = await resolve(track);
        if (updated.id == track.id && updated.cid.isNotEmpty) {
          resolved.add(updated);
        }
      } catch (error) {
        debugPrint(
          '[PlaylistService] backfill cid failed for ${track.id}: $error',
        );
      }
    }
    return resolved;
  }

  Future<void> _writeResolvedCids(
    String table,
    List<Music> resolved,
    Future<void> Function() reload,
  ) async {
    if (resolved.isEmpty) return;
    await _dbChecked.transaction((txn) async {
      for (final track in resolved) {
        await txn.update(
          table,
          {'cid': track.cid, 'payload': jsonEncode(track.toJson())},
          where: 'music_id = ? AND (cid = ? OR cid IS NULL)',
          whereArgs: [track.id, ''],
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
    await reload();
  }

  Future<void> _backfillFavorites(
    Future<Music> Function(Music) ensureCid,
  ) async {
    final snapshot = _favorites.value;
    for (final track in snapshot) {
      if (track.cid.isNotEmpty) continue;
      try {
        final updated = await ensureCid(track);
        if (updated.id != track.id || updated.cid.isEmpty) continue;
        await _writeFavorite(() async {
          final favorited = updated.copyWith(isFavorite: true);
          final count = await _dbChecked.update(
            'favorite',
            {'cid': updated.cid, 'payload': jsonEncode(favorited.toJson())},
            where: 'music_id = ? AND (cid = ? OR cid IS NULL)',
            whereArgs: [track.id, ''],
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          if (count > 0) await _loadFavorites();
        });
      } catch (error) {
        debugPrint(
          '[PlaylistService] backfill favorite cid failed for ${track.id}: $error',
        );
      }
    }
  }

  // ==================== helpers ====================

  Music? _decodeMusic(String payload) {
    try {
      return Music.fromJson(jsonDecode(payload) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  String _encodeMusicList(List<Music> musics) =>
      jsonEncode(musics.map((m) => m.toJson()).toList());

  int _findMusicIndex(List<Music> list, Music music) =>
      list.indexWhere((m) => m.key == music.key);

  /// 当前队列里的同一首曲目。
  ///
  /// 与 [_findMusicIndex] 的 (id, cid) 精确判等不同：空 cid 视为通配符，
  /// 让「先入列、后回填 cid」的队列项仍能被识别为同一首。
  int _findQueueIndex(List<Music> list, Music music) =>
      list.indexWhere((m) => m.sameTrackAs(music));

  Future<void> _serializeAdd(Future<void> Function() action) {
    final next = _addQueue.then((_) => action());
    // 链本身吞掉异常，调用方仍从 [next] 拿到失败。
    _addQueue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return next;
  }

  Map<String, Object?> _playlistRow(Playlist p) => {
    'id': p.id,
    'name': p.name,
    'description': p.description,
    'cover_url': p.coverUrl,
    'song_count': p.songCount,
    'total_duration_sec': p.totalDuration.inSeconds,
    'tag_ids': jsonEncode(p.tagIds),
    'source': p.source.name,
    'play_count': p.playCount,
    'created_at': p.createdAt.millisecondsSinceEpoch,
    'updated_at': p.updatedAt.millisecondsSinceEpoch,
    'last_played_at': p.lastPlayedAt?.millisecondsSinceEpoch,
    'is_default': p.isDefault ? 1 : 0,
    'created_by': p.createdBy,
  };

  Playlist? _rowToPlaylist(Map<String, Object?> row) {
    try {
      final tagIdsRaw = row['tag_ids'] as String?;
      final tagIds = tagIdsRaw == null
          ? <String>[]
          : (jsonDecode(tagIdsRaw) as List).cast<String>();
      return Playlist(
        id: row['id'] as String,
        name: row['name'] as String,
        description: row['description'] as String?,
        coverUrl: row['cover_url'] as String?,
        songCount: (row['song_count'] as int?) ?? 0,
        totalDuration: Duration(
          seconds: (row['total_duration_sec'] as int?) ?? 0,
        ),
        tagIds: tagIds,
        source: PlaylistSource.values.firstWhere(
          (e) => e.name == (row['source'] as String?),
          orElse: () => PlaylistSource.user,
        ),
        playCount: (row['play_count'] as int?) ?? 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (row['created_at'] as int?) ?? DateTime.now().millisecondsSinceEpoch,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (row['updated_at'] as int?) ?? DateTime.now().millisecondsSinceEpoch,
        ),
        lastPlayedAt: row['last_played_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row['last_played_at'] as int),
        isDefault: ((row['is_default'] as int?) ?? 0) != 0,
        createdBy: row['created_by'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _replacePayload(
    String table,
    Music m, {
    String? wherePlaylistId,
  }) async {
    await _dbChecked.update(
      table,
      {'payload': jsonEncode(m.toJson())},
      where: wherePlaylistId == null
          ? 'music_id = ? AND cid = ?'
          : 'playlist_id = ? AND music_id = ? AND cid = ?',
      whereArgs: wherePlaylistId == null
          ? [m.id, m.cid]
          : [wherePlaylistId, m.id, m.cid],
    );
  }

  // ==================== loaders ====================

  Future<void> _loadCurrentPlaylist() async {
    final rows = await _dbChecked.query('current_track', orderBy: 'seq ASC');

    // 队列行去重：旧版本曾把同一首以 (bvid,'') 和 (bvid,cid) 各插一份，
    // cid 回填后两行的 key 完全相同，播放列表的 ReorderableListView 就会
    // 撞 GlobalKey。这里在加载时收敛成一份，并顺手清掉落盘重复行。
    final kept = <({int seq, Music music})>[];
    final rewritten = <({int seq, Music music})>[];
    final removals = <int>[];
    final sourceToKept = <int>[];

    for (final row in rows) {
      final seq = row['seq'] as int;
      final music = _decodeMusic(row['payload'] as String);
      if (music == null) {
        sourceToKept.add(-1);
        continue;
      }

      final keptIndex = kept.indexWhere(
        (entry) => entry.music.sameTrackAs(music),
      );
      if (keptIndex == -1) {
        sourceToKept.add(kept.length);
        kept.add((seq: seq, music: music));
        continue;
      }

      sourceToKept.add(keptIndex);
      removals.add(seq);

      // 位置以最早一行为准，但元信息优先用 cid 已补齐的那份。
      final current = kept[keptIndex];
      if (current.music.cid.isEmpty && music.cid.isNotEmpty) {
        final merged = (seq: current.seq, music: music);
        kept[keptIndex] = merged;
        rewritten.add(merged);
      }
    }

    final list = kept.map((entry) => entry.music).toList();
    final previousIndex = _currentIndex.value;
    int? nextIndex;
    if (previousIndex != null &&
        previousIndex >= 0 &&
        previousIndex < sourceToKept.length) {
      final mapped = sourceToKept[previousIndex];
      nextIndex = mapped >= 0 && mapped < list.length ? mapped : null;
    }

    _currentPlaylist.value = list;
    _currentIndex.value = nextIndex;

    if (removals.isEmpty && rewritten.isEmpty) return;
    try {
      await _dbChecked.transaction((txn) async {
        for (final entry in rewritten) {
          await txn.update(
            'current_track',
            {
              'cid': entry.music.cid,
              'payload': jsonEncode(entry.music.toJson()),
            },
            where: 'seq = ?',
            whereArgs: [entry.seq],
          );
        }
        // SQLite 的变量上限通常是 999，按 400 一批删。
        for (var i = 0; i < removals.length; i += 400) {
          final chunk = removals.sublist(i, min(i + 400, removals.length));
          await txn.delete(
            'current_track',
            where: 'seq IN (${List.filled(chunk.length, '?').join(',')})',
            whereArgs: chunk,
          );
        }
      });
    } catch (e) {
      // 落盘失败不影响本次内存态（已经去重），下次加载再清。
      debugPrint('[PlaylistService] 清理 current_track 重复行失败: $e');
    }
  }

  Future<void> _loadPlayHistory() async {
    final rows = await _dbChecked.query(
      'play_history',
      orderBy: 'played_at DESC',
    );
    _playHistory.value = rows
        .map((r) => _decodeMusic(r['payload'] as String))
        .whereType<Music>()
        .toList();
  }

  Future<void> _loadFavorites() async {
    final rows = await _dbChecked.query(
      'favorite',
      columns: ['payload'],
      orderBy: 'sort_rank DESC, rowid DESC',
    );
    _favorites.value = rows
        .map((row) => _decodeMusic(row['payload'] as String))
        .whereType<Music>()
        .toList();
  }

  Future<void> _loadUserPlaylists() async {
    final rows = await _dbChecked.query(
      'playlist',
      where: 'is_default = ?',
      whereArgs: [0],
      orderBy: 'updated_at DESC',
    );
    _userPlaylists.value = rows
        .map(_rowToPlaylist)
        .whereType<Playlist>()
        .toList();
  }

  Future<void> _loadCustomTags() async {
    final rows = await _dbChecked.query('custom_tag');
    final customs = rows
        .map((r) {
          try {
            return PlaylistTag.fromJson(
              jsonDecode(r['payload'] as String) as Map<String, dynamic>,
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<PlaylistTag>()
        .toList();
    _allTags.value = [..._defaultTagsCache, ...customs];
  }

  // ==================== getters ====================

  ValueListenable<List<Music>> get currentPlaylist => _currentPlaylist;
  ValueListenable<int?> get currentIndex => _currentIndex;
  ValueListenable<List<Music>> get playHistory => _playHistory;
  ValueListenable<List<Music>> get favorites => _favorites;
  ValueListenable<List<Playlist>> get userPlaylists => _userPlaylists;
  ValueListenable<List<PlaylistTag>> get allTags => _allTags;
  ValueListenable<Playlist?> get currentPlaylistDetail =>
      _currentPlaylistDetail;

  List<Music> get playHistorySnapshot => _playHistory.value;
  List<Music> get favoritesSnapshot => _favorites.value;
  List<Playlist> get userPlaylistsSnapshot => _userPlaylists.value;

  Music? get currentMusic {
    final idx = _currentIndex.value;
    if (idx == null || idx < 0 || idx >= _currentPlaylist.value.length) {
      return null;
    }
    return _currentPlaylist.value[idx];
  }

  int get playlistLength => _currentPlaylist.value.length;
  int? get currentIndexSync => _currentIndex.value;
  int get historyCount => _playHistory.value.length;
  int get favoritesCount => _favorites.value.length;
  int get userPlaylistsCount => _userPlaylists.value.length;

  bool isSystemPlaylist(String playlistId) =>
      DefaultPlaylists.getById(playlistId) != null;

  List<Playlist> get systemPlaylists => DefaultPlaylists.all;

  // ==================== current playlist ====================

  ShuffleSession? _shuffle;

  // Explicit insertions outrank shuffle/repeat without changing the user's
  // preferred mode. New insertions go immediately after the current track.
  final List<Music> _upNext = [];
  Music? _upNextAnchor;

  void _clearUpNext() {
    _upNext.clear();
    _upNextAnchor = null;
  }

  Future<void> enqueueNext(Music track) => _serializeAdd(() async {
    final playing = currentMusic;
    if (playing == null || playing.sameTrackAs(track)) return;
    final entries = List<Music>.of(_currentPlaylist.value);
    final old = _findQueueIndex(entries, track);
    final existing = old < 0 ? track : entries.removeAt(old);
    final next = _findQueueIndex(entries, playing) + 1;
    final entry = existing.cid.isEmpty && track.cid.isNotEmpty
        ? track
        : existing;
    entries.insert(next, entry);
    if (old != next || !identical(entry, existing)) {
      await _rewriteCurrentPlaylistInOrder(entries, preserveSelection: true);
    }
    if (currentMusic?.sameTrackAs(playing) != true) return;
    if (_upNextAnchor?.sameTrackAs(playing) != true) _clearUpNext();
    _upNextAnchor = playing;
    _upNext.removeWhere((m) => m.sameTrackAs(entry));
    _upNext.insert(0, entry);
  });

  void resetShuffle({bool start = false}) {
    _shuffle = null;
    if (start) _shuffleForCurrentQueue(null);
  }

  ShuffleSession _shuffleForCurrentQueue(Random? random) {
    final session = _shuffle ??= ShuffleSession(random ?? Random());
    session.sync(_currentPlaylist.value);
    final current = currentMusic;
    if (current != null) session.select(current.key);
    return session;
  }

  int? firstShuffleIndex() =>
      _shuffleForCurrentQueue(null).next(_playHistory.value);

  /// Seed a reopened shuffle session only from actual, contiguous plays in
  /// this queue. Do not invent a predecessor when the restored song was not
  /// played (for example a failed offline selection).
  void restoreShuffleHistory() {
    final current = currentMusic;
    final history = _playHistory.value;
    if (current == null ||
        history.isEmpty ||
        history.first.key != current.key) {
      return;
    }
    final queue = _currentPlaylist.value;
    final keys = queue.map((m) => m.key).toSet();
    final recent = history.takeWhile((m) => keys.contains(m.key)).toList();
    final session = ShuffleSession(Random())..sync(queue);
    for (final m in recent.reversed) {
      session.select(m.key);
    }
    _shuffle = session;
  }

  void rewindShuffle() => _shuffle?.rewind();

  void setCurrentIndex(int index) {
    if (index >= 0 && index < _currentPlaylist.value.length) {
      final selected = _currentPlaylist.value[index];
      final queued = _findQueueIndex(_upNext, selected);
      if (queued >= 0) {
        _upNext.removeRange(0, queued + 1);
        _upNextAnchor = _upNext.isEmpty ? null : selected;
      } else {
        _clearUpNext();
      }
      _shuffle?.sync(_currentPlaylist.value);
      _shuffle?.select(_currentPlaylist.value[index].key);
      _currentIndex.value = index;
    } else {
      _currentIndex.value = null;
    }
  }

  Future<void> addToPlaylist(Music music) =>
      _serializeAdd(() => _addUniqueToCurrentPlaylist([music]));

  Future<void> addAllToPlaylist(List<Music> musics) {
    if (musics.isEmpty) return Future<void>.value();
    return _serializeAdd(() => _addUniqueToCurrentPlaylist(musics));
  }

  Future<void> _addUniqueToCurrentPlaylist(List<Music> musics) async {
    final unique = List<Music>.of(_currentPlaylist.value);
    final fresh = <Music>[];
    final enriched = <Music>[];
    for (final m in musics) {
      final idx = _findQueueIndex(unique, m);
      if (idx == -1) {
        unique.add(m);
        fresh.add(m);
      } else if (unique[idx].cid.isEmpty && m.cid.isNotEmpty) {
        // 同一首歌的详情版本：只更新队列里那条，不再追加第二份。
        unique[idx] = m;
        enriched.add(m);
      }
    }
    if (fresh.isEmpty && enriched.isEmpty) return;

    final db = _dbChecked;
    await db.transaction((txn) async {
      for (final m in fresh) {
        await txn.insert('current_track', {
          'music_id': m.id,
          'cid': m.cid,
          'payload': jsonEncode(m.toJson()),
        });
      }
      for (final m in enriched) {
        await txn.rawUpdate(
          'UPDATE current_track SET cid = ?, payload = ? '
          'WHERE seq = ('
          '  SELECT MIN(seq) FROM current_track '
          "  WHERE music_id = ? AND (cid = '' OR cid IS NULL)"
          ')',
          [m.cid, jsonEncode(m.toJson()), m.id],
        );
      }
    });
    await _loadCurrentPlaylist();
  }

  Future<void> updateToPlaylist(Music music) async {
    final idx = _findMusicIndex(_currentPlaylist.value, music);
    if (idx != -1) {
      await _dbChecked.update(
        'current_track',
        {'payload': jsonEncode(music.toJson())},
        where: 'music_id = ? AND cid = ?',
        whereArgs: [music.id, music.cid],
      );
      final newList = List<Music>.from(_currentPlaylist.value);
      newList[idx] = music;
      _currentPlaylist.value = newList;
      return;
    }

    // cid 变化回退路径：调用方拿到的 music.cid 是新值，但 DB 中旧行 cid 还为空
    // （首次 ensureCid 之后）。按 (id, cid="") 找到旧行，原地更新 cid + payload，
    // seq 不动 → 列表顺序不变。
    final rows = await _dbChecked.query(
      'current_track',
      columns: ['seq'],
      where: 'music_id = ? AND (cid = ? OR cid IS NULL)',
      whereArgs: [music.id, ''],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await _dbChecked.update(
      'current_track',
      {'cid': music.cid, 'payload': jsonEncode(music.toJson())},
      where: 'seq = ?',
      whereArgs: [rows.first['seq'] as int],
    );
    final playlist = _currentPlaylist.value;
    for (var i = 0; i < playlist.length; i++) {
      if (playlist[i].id == music.id && playlist[i].cid.isEmpty) {
        final newList = List<Music>.from(playlist);
        newList[i] = music;
        _currentPlaylist.value = newList;
        return;
      }
    }
    await _loadCurrentPlaylist();
  }

  /// 从当前队列移除一首曲目。
  ///
  /// 只做数据与索引记账：删的是播放器里装载着的那首时，指针落到删除位置
  /// 上的后继（删到队尾环绕回队首），播放侧由调用方接续。
  Future<void> removeFromPlaylist(Music music) async {
    final list = _currentPlaylist.value;
    final removeIdx = _findQueueIndex(list, music);
    if (removeIdx == -1) return;
    final removed = list[removeIdx];

    // 同步从内存中移除，让 UI 在同一帧 rebuild（Dismissible 要求 onDismissed
    // 触发后父级立刻把 widget 从树中移除，否则会触发 "still in tree" 断言）
    final newList = List<Music>.from(list)..removeAt(removeIdx);
    _currentPlaylist.value = newList;

    final currentIdx = _currentIndex.value;
    if (currentIdx != null) {
      if (removeIdx == currentIdx) {
        // 指针落到删除位置上的后继曲目，删到队尾时按 next 的环绕语义回到队首。
        _currentIndex.value = newList.isEmpty
            ? null
            : removeIdx % newList.length;
      } else if (removeIdx < currentIdx) {
        _currentIndex.value = currentIdx - 1;
      }
    }

    await _dbChecked.transaction((txn) async {
      await txn.delete(
        'current_track',
        where: 'music_id = ? AND cid = ?',
        whereArgs: [removed.id, removed.cid],
      );
      if (removeIdx == currentIdx) await bookmarks.clearQueue(txn);
    });
    await _loadCurrentPlaylist();
  }

  Future<void> clearPlaylist() => _serializeAdd(_clearQueueNow);

  Future<void> _clearQueueNow() async {
    _clearUpNext();
    await _dbChecked.transaction((txn) async {
      await txn.delete('current_track');
      await bookmarks.clearQueue(txn);
    });
    resetShuffle();
    _currentPlaylist.value = [];
    _currentIndex.value = null;
  }

  Future<void> insertToPlaylist(Music music, int index) async {
    if (index < 0 || index > _currentPlaylist.value.length) return;
    final list = List<Music>.from(_currentPlaylist.value);
    list.insert(index, music);
    await _rewriteCurrentPlaylistInOrder(list);
  }

  Future<void> moveInPlaylist(int from, int to) async {
    if (from == to) return;
    final list = _currentPlaylist.value;
    if (from < 0 || from >= list.length || to < 0 || to >= list.length) return;

    final currentIdx = _currentIndex.value;
    if (currentIdx != null) {
      if (from == currentIdx) {
        _currentIndex.value = to;
      } else if (from < currentIdx && to >= currentIdx) {
        _currentIndex.value = currentIdx - 1;
      } else if (from > currentIdx && to <= currentIdx) {
        _currentIndex.value = currentIdx + 1;
      }
    }

    final moved = List<Music>.from(list);
    final m = moved.removeAt(from);
    moved.insert(to, m);
    await _rewriteCurrentPlaylistInOrder(moved);
  }

  /// 从歌单接管播放时，一次事务替换旧队列和旧断点，避免中途留下空队列。
  Future<void> replaceQueue(List<Music> musics) => _serializeAdd(
    () => _rewriteCurrentPlaylistInOrder(musics, replace: true),
  );

  Future<void> _rewriteCurrentPlaylistInOrder(
    List<Music> musics, {
    bool replace = false,
    bool preserveSelection = false,
  }) async {
    final unique = <Music>[];
    for (final music in musics) {
      final index = _findQueueIndex(unique, music);
      if (index < 0) {
        unique.add(music);
      } else if (unique[index].cid.isEmpty && music.cid.isNotEmpty) {
        unique[index] = music;
      }
    }
    if (unique.isEmpty) {
      await _clearQueueNow();
      return;
    }
    final db = _dbChecked;
    await db.transaction((txn) async {
      await txn.delete('current_track');
      if (replace) await bookmarks.clearQueue(txn);
      for (final m in unique) {
        await txn.insert('current_track', {
          'music_id': m.id,
          'cid': m.cid,
          'payload': jsonEncode(m.toJson()),
        });
      }
    });
    if (replace) {
      _clearUpNext();
      _currentIndex.value = null;
      resetShuffle();
    }
    if (preserveSelection) {
      // Resolve against the live selection when the transaction completes;
      // moving a row before it must not change the item actually playing.
      final selected = currentMusic;
      final index = selected == null ? -1 : _findQueueIndex(unique, selected);
      _currentPlaylist.value = unique;
      _currentIndex.value = index < 0 ? null : index;
      return;
    }
    await _loadCurrentPlaylist();
  }

  int? getNextIndex(PlayMode playMode, {Random? random}) {
    final currentIdx = _currentIndex.value;
    final list = _currentPlaylist.value;
    if (currentIdx == null || currentIdx >= list.length) return null;
    if (_upNextAnchor?.sameTrackAs(list[currentIdx]) == true) {
      for (final entry in _upNext) {
        final index = _findQueueIndex(list, entry);
        if (index >= 0 && index != currentIdx) return index;
      }
    }
    switch (playMode) {
      case PlayMode.sequential:
        return (currentIdx + 1) % list.length;
      case PlayMode.loop:
        return currentIdx;
      case PlayMode.shuffle:
        return _shuffleForCurrentQueue(random).next(_playHistory.value);
    }
  }

  int? getPreviousIndex(PlayMode playMode, {Random? random}) {
    final currentIdx = _currentIndex.value;
    final list = _currentPlaylist.value;
    if (currentIdx == null || list.isEmpty) return null;
    switch (playMode) {
      case PlayMode.sequential:
        return (currentIdx - 1 + list.length) % list.length;
      case PlayMode.loop:
        return currentIdx;
      case PlayMode.shuffle:
        return _shuffleForCurrentQueue(random).previous;
    }
  }

  // ==================== play history ====================

  Future<void> addToPlayHistory(Music music) async {
    final db = _dbChecked;
    await db.transaction((txn) async {
      await txn.delete(
        'play_history',
        where: 'music_id = ? AND cid = ?',
        whereArgs: [music.id, music.cid],
      );
      final maxRow = await txn.rawQuery(
        'SELECT MAX(played_at) AS mx FROM play_history',
      );
      final mx = (maxRow.first['mx'] as int?) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      final playedAt = now > mx ? now : mx + 1;

      await txn.insert('play_history', {
        'music_id': music.id,
        'cid': music.cid,
        'payload': jsonEncode(music.toJson()),
        'played_at': playedAt,
      });

      final cutoffRow = await txn.rawQuery(
        'SELECT played_at FROM play_history '
        'ORDER BY played_at DESC LIMIT 1 OFFSET ?',
        [_maxHistorySize - 1],
      );
      if (cutoffRow.isNotEmpty) {
        final cutoff = cutoffRow.first['played_at'] as int;
        await txn.delete(
          'play_history',
          where: 'played_at < ?',
          whereArgs: [cutoff],
        );
      }
    });
    await _loadPlayHistory();
  }

  /// 从播放历史移除一首曲目。
  Future<void> removeFromPlayHistory(Music music) async {
    await _dbChecked.delete(
      'play_history',
      where: 'music_id = ? AND cid = ?',
      whereArgs: [music.id, music.cid],
    );
    final newList = List<Music>.from(_playHistory.value)
      ..removeWhere((m) => m.key == music.key);
    _playHistory.value = newList;
  }

  Future<void> clearPlayHistory() async {
    await _dbChecked.delete('play_history');
    _playHistory.value = [];
  }

  // ==================== favorites ====================

  bool isFavorite(Music music) {
    return _findMusicIndex(_favorites.value, music) != -1;
  }

  Future<T> _writeFavorite<T>(Future<T> Function() action) {
    final write = _favoriteWrites.then((_) async {
      await initialize();
      return action();
    });
    _favoriteWrites = write.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return write;
  }

  Future<bool> toggleFavorite(Music music) => _writeFavorite(() async {
    final added = !isFavorite(music);
    await _setFavorite(music, added);
    return added;
  });

  Future<void> addToFavorites(Music music) =>
      _writeFavorite(() => _setFavorite(music, true));

  Future<void> removeFromFavorites(Music music) =>
      _writeFavorite(() => _setFavorite(music, false));

  Future<void> _setFavorite(Music music, bool favorite) async {
    if (favorite == isFavorite(music)) return;
    final updated = music.copyWith(isFavorite: favorite);
    if (favorite) {
      await _dbChecked.rawInsert(
        'INSERT OR REPLACE INTO favorite (music_id, cid, payload, added_at, sort_rank) '
        'SELECT ?, ?, ?, ?, COALESCE(MAX(sort_rank), 0) + 1 FROM favorite',
        [
          music.id,
          music.cid,
          jsonEncode(updated.toJson()),
          DateTime.now().millisecondsSinceEpoch,
        ],
      );
      _favorites.value = [updated, ..._favorites.value];
    } else {
      await _dbChecked.delete(
        'favorite',
        where: 'music_id = ? AND cid = ?',
        whereArgs: [music.id, music.cid],
      );
      _favorites.value = _favorites.value
          .where((track) => track.key != music.key)
          .toList();
    }

    try {
      await _propagateFavoriteFlag(updated, favorite);
    } catch (error) {
      // 收藏本身已落盘，附带的镜像更新失败不改变结果。
      debugPrint('Failed to update favorite flag in other lists: $error');
    }
  }

  /// 把 `isFavorite` 标志同步到当前播放列表 / 播放历史的镜像和落盘行里，
  /// 与历史 `_updateFavoriteStatusInLists` 等价。
  Future<void> _propagateFavoriteFlag(Music updated, bool isFavorite) async {
    final list = _currentPlaylist.value;
    for (var i = 0; i < list.length; i++) {
      if (list[i].key == updated.key) {
        final newList = List<Music>.from(list);
        final track = list[i].copyWith(isFavorite: isFavorite);
        newList[i] = track;
        _currentPlaylist.value = newList;
        await _replacePayload('current_track', track);
        break;
      }
    }

    final history = _playHistory.value;
    for (var i = 0; i < history.length; i++) {
      if (history[i].key == updated.key) {
        final newHistory = List<Music>.from(history);
        final track = history[i].copyWith(isFavorite: isFavorite);
        newHistory[i] = track;
        _playHistory.value = newHistory;
        await _replacePayload('play_history', track);
        break;
      }
    }

    for (final playlist in _userPlaylists.value) {
      final rows = await _dbChecked.query(
        'playlist_song',
        where: 'playlist_id = ? AND music_id = ? AND cid = ?',
        whereArgs: [playlist.id, updated.id, updated.cid],
      );
      final track = rows.isEmpty
          ? null
          : _decodeMusic(rows.first['payload'] as String);
      if (track != null) {
        await _replacePayload(
          'playlist_song',
          track.copyWith(isFavorite: isFavorite),
          wherePlaylistId: playlist.id,
        );
      }
    }
  }

  // ==================== user playlists (CRUD) ====================

  Playlist? getPlaylistInfo(String playlistId) {
    try {
      return _userPlaylists.value.firstWhere((p) => p.id == playlistId);
    } catch (_) {
      return null;
    }
  }

  Future<Playlist?> getPlaylistDetail(String playlistId) async {
    if (isSystemPlaylist(playlistId)) {
      return _buildSystemPlaylistDetail(playlistId);
    }
    final info = getPlaylistInfo(playlistId);
    if (info == null) return null;
    final songs = await loadPlaylistSongs(playlistId);
    return info.copyWith(songs: songs);
  }

  Future<Playlist?> getSystemPlaylistDetail(String playlistId) async {
    if (!isSystemPlaylist(playlistId)) return null;
    return _buildSystemPlaylistDetail(playlistId);
  }

  Future<Playlist?> _buildSystemPlaylistDetail(String playlistId) async {
    final sys = DefaultPlaylists.getById(playlistId);
    if (sys == null) return null;
    final songs = await getSystemPlaylistSongs(playlistId);
    return sys.copyWith(songs: songs, songCount: songs.length);
  }

  Future<List<Music>> getSystemPlaylistSongs(String playlistId) async {
    switch (playlistId) {
      case 'favorites':
        return _favorites.value;
      case 'history':
        return _playHistory.value;
      case 'recommended':
        return loadPlaylistSongs('recommended');
      default:
        return <Music>[];
    }
  }

  Future<Playlist> createPlaylist({
    required String name,
    String? description,
    List<String> tagIds = const [],
    PlaylistSource source = PlaylistSource.user,
  }) async {
    final now = DateTime.now();
    final playlist = Playlist(
      id: 'playlist_${now.millisecondsSinceEpoch}',
      name: name,
      description: description,
      tagIds: tagIds,
      source: source,
      createdAt: now,
      updatedAt: now,
    );
    await _dbChecked.insert('playlist', _playlistRow(playlist));
    await _loadUserPlaylists();
    return playlist;
  }

  Future<void> deletePlaylist(String playlistId) async {
    if (isSystemPlaylist(playlistId)) return;
    final db = _dbChecked;
    await db.transaction((txn) async {
      await txn.delete(
        'playlist_song',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      await bookmarks.deletePlaylist(txn, playlistId);
      await txn.delete(
        'playlist',
        where: 'id = ? AND is_default = 0',
        whereArgs: [playlistId],
      );
    });
    await _loadUserPlaylists();
  }

  Future<void> renamePlaylist(String playlistId, String newName) async {
    await _updateUserPlaylist(playlistId, {
      'name': newName,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> updatePlaylistDescription(
    String playlistId,
    String? description,
  ) async {
    await _updateUserPlaylist(playlistId, {
      'description': description,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _updateUserPlaylist(
    String playlistId,
    Map<String, Object?> patch,
  ) async {
    if (isSystemPlaylist(playlistId)) return;
    final count = await _dbChecked.update(
      'playlist',
      patch,
      where: 'id = ? AND is_default = 0',
      whereArgs: [playlistId],
    );
    if (count > 0) {
      await _loadUserPlaylists();
    }
  }

  Future<void> addTagToPlaylist(String playlistId, String tagId) async {
    final info = getPlaylistInfo(playlistId);
    if (info == null || info.tagIds.contains(tagId)) return;
    await _updateUserPlaylist(playlistId, {
      'tag_ids': jsonEncode([...info.tagIds, tagId]),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> removeTagFromPlaylist(String playlistId, String tagId) async {
    final info = getPlaylistInfo(playlistId);
    if (info == null || !info.tagIds.contains(tagId)) return;
    await _updateUserPlaylist(playlistId, {
      'tag_ids': jsonEncode(info.tagIds.where((t) => t != tagId).toList()),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  List<Playlist> filterPlaylistsByTag(String tagId) {
    return _userPlaylists.value.where((p) => p.tagIds.contains(tagId)).toList();
  }

  void setCurrentPlaylistDetail(Playlist? playlist) {
    _currentPlaylistDetail.value = playlist;
  }

  // ==================== playlist songs ====================

  Future<List<Music>> loadPlaylistSongs(String playlistId) async {
    final rows = await _dbChecked.query(
      'playlist_song',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position ASC',
    );
    return rows
        .map((r) => _decodeMusic(r['payload'] as String))
        .whereType<Music>()
        .toList();
  }

  Future<bool> addSongsToPlaylist(
    String playlistId,
    List<Music> newSongs,
  ) async {
    if (newSongs.isEmpty) return false;
    if (isSystemPlaylist(playlistId) && playlistId != 'recommended') {
      return false;
    }

    final db = _dbChecked;
    var added = 0;
    var updatedRowCountOrCover = false;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'playlist_song',
        columns: ['music_id', 'cid'],
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      final existingKeys = existing
          .map((r) => '${r['music_id']}_${r['cid']}')
          .toSet();
      final maxPosRow = await txn.rawQuery(
        'SELECT COALESCE(MAX(position), -1) AS mx '
        'FROM playlist_song WHERE playlist_id = ?',
        [playlistId],
      );
      var pos = (maxPosRow.first['mx'] as int?) ?? -1;

      for (final m in newSongs) {
        final key = m.key;
        if (existingKeys.contains(key)) continue;
        existingKeys.add(key);
        pos += 1;
        await txn.insert('playlist_song', {
          'playlist_id': playlistId,
          'music_id': m.id,
          'cid': m.cid,
          'position': pos,
          'payload': jsonEncode(m.toJson()),
          'added_at': DateTime.now().millisecondsSinceEpoch,
        });
        added += 1;
      }

      if (added > 0) {
        final countRow = await txn.rawQuery(
          'SELECT COUNT(*) AS c FROM playlist_song WHERE playlist_id = ?',
          [playlistId],
        );
        final count = (countRow.first['c'] as int?) ?? 0;

        String? coverUrl;
        if (!isSystemPlaylist(playlistId)) {
          final firstRow = await txn.query(
            'playlist_song',
            where: 'playlist_id = ?',
            whereArgs: [playlistId],
            orderBy: 'position ASC',
            limit: 1,
          );
          if (firstRow.isNotEmpty) {
            final m = _decodeMusic(firstRow.first['payload'] as String);
            if (m != null && m.safeCoverUrl.isNotEmpty) {
              coverUrl = m.safeCoverUrl;
            }
          }
        }

        final update = <String, Object?>{
          'song_count': count,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        };
        if (coverUrl != null) update['cover_url'] = coverUrl;

        final updated = await txn.update(
          'playlist',
          update,
          where: 'id = ?',
          whereArgs: [playlistId],
        );
        if (updated > 0) updatedRowCountOrCover = true;
      }
    });

    if (updatedRowCountOrCover) {
      await _loadUserPlaylists();
    }
    return added > 0;
  }

  Future<bool> addSongToUserPlaylist(String playlistId, Music music) async {
    return addSongsToPlaylist(playlistId, [music]);
  }

  Future<void> removeSongsFromPlaylist(
    String playlistId,
    List<Music> songsToRemove,
  ) async {
    if (isSystemPlaylist(playlistId) && playlistId != 'recommended') return;
    final db = _dbChecked;
    var touchedPlaylistRow = false;
    await db.transaction((txn) async {
      for (final m in songsToRemove) {
        await txn.delete(
          'playlist_song',
          where: 'playlist_id = ? AND music_id = ? AND cid = ?',
          whereArgs: [playlistId, m.id, m.cid],
        );
      }
      final countRow = await txn.rawQuery(
        'SELECT COUNT(*) AS c FROM playlist_song WHERE playlist_id = ?',
        [playlistId],
      );
      final count = (countRow.first['c'] as int?) ?? 0;
      final updated = await txn.update(
        'playlist',
        {
          'song_count': count,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [playlistId],
      );
      if (updated > 0) touchedPlaylistRow = true;
    });
    if (touchedPlaylistRow) {
      await _loadUserPlaylists();
    }
  }

  /// 用传入歌曲列表的首项封面做歌单封面（仅当现有封面为空时使用）。
  /// 兼容旧 `updatePlaylistCover` 行为。
  Future<void> updatePlaylistCover(String playlistId, List<Music> songs) async {
    if (isSystemPlaylist(playlistId)) return;
    if (songs.isEmpty) return;
    final coverUrl = songs.first.safeCoverUrl;
    if (coverUrl.isEmpty) return;
    final info = getPlaylistInfo(playlistId);
    if (info == null) return;
    if ((info.coverUrl ?? '').isNotEmpty && info.coverUrl == coverUrl) {
      return;
    }
    await _updateUserPlaylist(playlistId, {
      'cover_url': coverUrl,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ==================== tags ====================

  Map<TagCategory, List<PlaylistTag>> getTagsByCategory() {
    final tags = _allTags.value;
    return {
      for (final c in TagCategory.values)
        c: tags.where((t) => t.category == c).toList(),
    };
  }

  PlaylistTag? getTagById(String tagId) {
    try {
      return _allTags.value.firstWhere((t) => t.id == tagId);
    } catch (_) {
      return null;
    }
  }

  Future<PlaylistTag> createCustomTag({
    required String name,
    required String nameCn,
    int colorValue = 0xFF636E72,
  }) async {
    final now = DateTime.now();
    final tag = PlaylistTag(
      id: 'custom_${now.millisecondsSinceEpoch}',
      name: name,
      nameCn: nameCn,
      category: TagCategory.custom,
      colorValue: colorValue,
      isSystem: false,
    );
    await _dbChecked.insert('custom_tag', {
      'id': tag.id,
      'payload': jsonEncode(tag.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _allTags.value = [..._allTags.value, tag];
    return tag;
  }

  // ==================== watch helpers (compat) ====================

  ValueListenable<List<Music>> watchPlayHistory() => _playHistory;
  ValueListenable<List<Music>> watchFavorites() => _favorites;
  ValueListenable<List<Playlist>> watchUserPlaylists() => _userPlaylists;
  ValueListenable<List<PlaylistTag>> watchTags() => _allTags;

  // ==================== export / import / clear ====================

  /// 备份导出: 返回与旧 `data_migration_page.dart` 兼容的 key 字符串 map。
  ///
  /// 除历史 / 收藏 / 歌单外，还带上当前播放队列、自定义标签和 kv 表。
  Future<Map<String, String?>> exportForBackup() async {
    final db = _dbChecked;
    final result = <String, String?>{};

    result['current_queue'] = _encodeMusicList(_currentPlaylist.value);
    result['play_history'] = _encodeMusicList(_playHistory.value);
    result['favorites'] = _encodeMusicList(_favorites.value);
    result['custom_tags'] = jsonEncode(
      _allTags.value
          .where((tag) => !tag.isSystem)
          .map((tag) => tag.toJson())
          .toList(),
    );

    final kvRows = await db.query('kv');
    result['kv'] = jsonEncode({
      for (final row in kvRows)
        if (row['k'] is String && row['v'] is String)
          row['k'] as String: row['v'] as String,
    });

    final playlistRows = await db.query('playlist');
    final playlistObjects = <Map<String, dynamic>>[];
    for (final row in playlistRows) {
      final p = _rowToPlaylist(row);
      if (p == null) continue;
      final id = p.id;
      final songs = await loadPlaylistSongs(id);
      final json = p.copyWith(songCount: songs.length).toJson();
      playlistObjects.add(json);
      result['playlist_info_$id'] = jsonEncode(json);
      result['playlist_songs_$id'] = _encodeMusicList(songs);
    }
    result['user_playlists_enhanced'] = jsonEncode(playlistObjects);
    result['user_playlists'] = jsonEncode(
      playlistObjects.map((j) => j['id']).toList(),
    );

    return result;
  }

  /// Direct database imports are still validated and atomic. Absent legacy
  /// sections leave the corresponding local collection untouched.
  Future<void> importFromBackup(Map<String, dynamic> data) =>
      applyLibraryBackup(LibraryBackup.parse(data), merge: false);

  Future<void> applyLibraryBackup(
    LibraryBackup backup, {
    required bool merge,
    String? commitId,
  }) => _writeFavorite(() async {
    final db = _dbChecked;
    await db.transaction((txn) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final queue = backup.queue;
      if (!merge && queue != null) {
        await txn.delete('current_track');
        for (final m in queue) {
          await txn.insert('current_track', {
            'music_id': m.id,
            'cid': m.cid,
            'payload': jsonEncode(m.toJson()),
          });
        }
      }
      Future<void> appendTracks(
        String table,
        List<Music>? tracks,
        String rankKey,
      ) async {
        if (tracks == null) return;
        if (!merge) await txn.delete(table);
        final rows = await txn.rawQuery(
          'SELECT MIN($rankKey) AS first FROM $table',
        );
        var rank =
            (rows.first['first'] as int? ??
                (table == 'favorite' ? tracks.length : now) + 1) -
            1;
        for (final song in tracks) {
          final m = table == 'favorite' ? song.withFavorite(true) : song;
          await txn.insert(table, {
            'music_id': m.id,
            'cid': m.cid,
            'payload': jsonEncode(m.toJson()),
            rankKey: rank--,
            if (table == 'favorite') 'added_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }

      await appendTracks('play_history', backup.history, 'played_at');
      await appendTracks('favorite', backup.favorites, 'sort_rank');

      final tags = backup.tags;
      if (tags != null) {
        if (!merge) await txn.delete('custom_tag');
        for (final tag in tags.where((t) => !t.isSystem)) {
          await txn.insert('custom_tag', {
            'id': tag.id,
            'payload': jsonEncode(tag.toJson()),
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      final kv = backup.kv;
      if (!merge && kv != null) {
        await txn.delete('kv');
        for (final entry in kv.entries) {
          await txn.insert('kv', {'k': entry.key, 'v': entry.value});
        }
      }
      if (!merge && kv == null) {
        if (queue != null) await txn.delete('kv', where: "k = 'resume.queue'");
        if (backup.hasPlaylistIndex) {
          await txn.delete('kv', where: "k GLOB 'resume.playlist.*'");
        }
      }
      if (!merge && backup.hasPlaylistIndex) {
        await txn.delete('playlist_song');
        await txn.delete('playlist');
      }
      for (final p in backup.playlists.values) {
        await txn.insert(
          'playlist',
          _playlistRow(p),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final entry in backup.songs.entries) {
        final id = entry.key;
        final rows = await txn.rawQuery(
          'SELECT MAX(position) AS last FROM playlist_song WHERE playlist_id = ?',
          [id],
        );
        var pos = (rows.first['last'] as int? ?? -1) + 1;
        for (final m in entry.value) {
          await txn.insert('playlist_song', {
            'playlist_id': id,
            'music_id': m.id,
            'cid': m.cid,
            'position': pos++,
            'payload': jsonEncode(m.toJson()),
            'added_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await txn.rawUpdate(
          'UPDATE playlist SET song_count = (SELECT COUNT(*) FROM playlist_song WHERE playlist_id = ?) WHERE id = ?',
          [id, id],
        );
      }
      if (commitId != null) await ImportJournal.commit(txn, commitId);
    });
    try {
      if (merge) {
        // Do not reset the playing index, queue or in-memory playback bookmarks
        // merely because a library was merged.
        await _loadFavorites();
        await _loadPlayHistory();
        await _loadUserPlaylists();
        await _loadCustomTags();
      } else {
        await _loadAll();
      }
    } catch (_) {
      // A read/notification failure *after commit* is not a failed restore:
      // the new library is complete on disk; startup reloads it from SQLite.
      debugPrint('[PlaylistService] 曲库已提交，重启后将刷新显示');
    }
  });

  /// 清除所有列表数据。Settings/cookies/login 不在范围内。
  Future<void> clearAllUserData() => _writeFavorite(() async {
    final db = _dbChecked;
    await db.transaction((txn) async {
      await txn.delete('current_track');
      await txn.delete('play_history');
      await txn.delete('favorite');
      await txn.delete('playlist_song');
      await txn.delete('playlist');
      await txn.delete('custom_tag');
      await txn.delete('kv');
    });
    await _loadAll();
  });

  Future<void> dispose() async {
    // sqflite 数据库由 AppDatabase 单例持有, 此处不需要关闭
  }
}
