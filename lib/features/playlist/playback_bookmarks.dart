import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/play_mode.dart';

/// 只保存定位所需的数据。标题、封面和播放地址均以重开后的曲目为准。
class PlaybackBookmark {
  const PlaybackBookmark({
    required this.id,
    required this.cid,
    this.position = Duration.zero,
    this.mode = PlayMode.sequential,
    this.playlistId,
  });

  final String id;
  final String cid;
  final Duration position;
  final PlayMode mode;
  final String? playlistId;

  /// 优先精确匹配分 P。旧记录的空 cid 只在没有歧义时才允许回填。
  int findIn(List<Music> songs) {
    var fallback = -1;
    var matches = 0;
    for (var i = 0; i < songs.length; i++) {
      final song = songs[i];
      if (song.id != id) continue;
      if (cid.isNotEmpty && song.cid == cid) return i;
      matches++;
      if (song.cid.isEmpty || cid.isEmpty) fallback = i;
    }
    return matches == 1 ? fallback : -1;
  }

  String encode() => jsonEncode({
    'id': id,
    'cid': cid,
    'positionMs': position.inMilliseconds,
    'mode': mode.name,
    'playlistId': playlistId,
  });

  static PlaybackBookmark? decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['id'] is! String || data['cid'] is! String) {
        return null;
      }
      final id = data['id'] as String;
      if (id.isEmpty) return null;
      final ms = data['positionMs'];
      final source = data['playlistId'];
      return PlaybackBookmark(
        id: id,
        cid: data['cid'] as String,
        position: ms is int && ms > 0 && ms <= 0x7fffffffffffffff ~/ 1000
            ? Duration(milliseconds: ms)
            : Duration.zero,
        mode: PlayMode.values.firstWhere(
          (mode) => mode.name == data['mode'],
          orElse: () => PlayMode.sequential,
        ),
        playlistId: source is String ? source : null,
      );
    } on FormatException {
      return null;
    }
  }
}

/// 底栏跟随当前队列，歌单保留各自的断点。漫游和临时队列只更新底栏。
class PlaybackBookmarks extends ChangeNotifier {
  static const _queueKey = 'resume.queue';
  static const _playlistPrefix = 'resume.playlist.';
  final _byPlaylist = <String, PlaybackBookmark>{};
  PlaybackBookmark? _current;
  Database? _db;

  PlaybackBookmark? get current => _current;
  PlaybackBookmark? forPlaylist(String? id) => _byPlaylist[id];

  Future<void> load(Database db, List<Music> queue, List<Music> history) async {
    _db = db;
    _byPlaylist.clear();
    _current = null;
    final rows = await db.query('kv', where: "k GLOB 'resume.*'");
    var hasQueueRecord = false;
    for (final row in rows) {
      final key = row['k'] as String;
      final mark = PlaybackBookmark.decode(row['v']);
      if (key == _queueKey) {
        hasQueueRecord = true;
        _current = mark;
      } else if (mark != null &&
          mark.playlistId != null &&
          key == '$_playlistPrefix${mark.playlistId}') {
        _byPlaylist[mark.playlistId!] = mark;
      }
    }
    // 旧版本只有历史和队列。只认最近一首，不从更早的历史中猜测。
    if (!hasQueueRecord && history.isNotEmpty) {
      final song = history.first;
      _current = PlaybackBookmark(id: song.id, cid: song.cid);
    }
    if ((_current?.findIn(queue) ?? -1) < 0) _current = null;
    notifyListeners();
  }

  Future<void> save(PlaybackBookmark mark) async {
    final db = _db;
    if (db == null) return;
    final source = mark.playlistId;
    final value = mark.encode();
    try {
      final savedToPlaylist = await db.transaction((txn) async {
        await txn.insert('kv', {
          'k': _queueKey,
          'v': value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        if (source == null) return false;
        // 临时插播、已移出歌单的曲目不能盖掉原歌单的断点。
        final favorite = source == 'favorites';
        const track = "music_id = ? AND (cid = ? OR cid = '' OR cid IS NULL)";
        final member = await txn.query(
          favorite ? 'favorite' : 'playlist_song',
          columns: ['music_id'],
          where: favorite ? track : 'playlist_id = ? AND $track',
          whereArgs: [if (!favorite) source, mark.id, mark.cid],
          limit: 1,
        );
        if (member.isEmpty) return false;
        await txn.insert('kv', {
          'k': '$_playlistPrefix$source',
          'v': value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return true;
      });
      _current = mark;
      if (savedToPlaylist) _byPlaylist[source!] = mark;
      notifyListeners();
    } catch (error) {
      // 断点写入失败不应打断已经开始的播放。
      debugPrint('[PlaybackBookmarks] 保存播放位置失败: $error');
    }
  }

  /// 和删除队列放在同一事务。空标记区分主动清空与尚未升级的旧库。
  Future<void> clearQueue(Transaction txn) async {
    await txn.insert('kv', {
      'k': _queueKey,
      'v': '',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _current = null;
  }

  Future<void> deletePlaylist(Transaction txn, String id) async {
    await txn.delete('kv', where: 'k = ?', whereArgs: ['$_playlistPrefix$id']);
    _byPlaylist.remove(id);
  }
}
