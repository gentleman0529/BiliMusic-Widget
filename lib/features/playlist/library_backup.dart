import 'dart:convert';

import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/playlist.dart';
import 'package:bilimusic/domain/playlist_tag.dart';

/// Parse the complete nested payload before the importer changes any state.
/// Older exports use JSON strings for collections; some versions used arrays.
class LibraryBackup {
  LibraryBackup._();

  List<Music>? queue, history, favorites;
  List<PlaylistTag>? tags;
  Map<String, String>? kv;
  final playlists = <String, Playlist>{};
  final songs = <String, List<Music>>{};
  bool hasPlaylistIndex = false;

  bool get canReplace =>
      favorites != null &&
      history != null &&
      hasPlaylistIndex &&
      playlists.keys.every(songs.containsKey);

  static LibraryBackup parse(Map<String, dynamic> data) {
    final result = LibraryBackup._();
    Object? unpack(String key) {
      final value = data[key];
      return value is String ? jsonDecode(value) : value;
    }

    Never bad(String key) => throw FormatException('备份字段 $key 损坏');
    T checked<T>(String key, T Function() read) {
      try {
        return read();
      } catch (_) {
        bad(key);
      }
    }

    List<T>? list<T>(String key, T Function(Object?) convert) {
      if (!data.containsKey(key) || data[key] == null) return null;
      return checked(key, () => (unpack(key) as List).map(convert).toList());
    }

    String id(Object? value) {
      if (value is! String || value.trim().isEmpty) bad('id');
      return value;
    }

    Music song(Object? entry) {
      final json = Map<String, dynamic>.from(entry as Map);
      id(json['id']);
      final track = Music.fromJson(json);
      if (track.currentPageIndex < 0) bad('currentPageIndex');
      return track;
    }

    Playlist playlist(Object? entry, {String? expectedId}) {
      final json = Map<String, dynamic>.from(entry as Map);
      if (expectedId != null) json['id'] ??= expectedId;
      final key = id(json['id']);
      if (expectedId != null && key != expectedId) bad('playlist_info');
      id(json['name']);
      return Playlist.fromJson(json);
    }

    result.queue = list('current_queue', song);
    result.history = list('play_history', song);
    result.favorites = list('favorites', song);
    result.tags = list('custom_tags', (e) {
      final tag = PlaylistTag.fromJson(Map<String, dynamic>.from(e as Map));
      id(tag.id);
      return tag;
    });
    if (data['kv'] != null) {
      result.kv = checked(
        'kv',
        () => Map<String, String>.from(unpack('kv') as Map),
      );
    }
    final index = list('user_playlists', id);
    final enhanced = list('user_playlists_enhanced', (e) => playlist(e));
    if (index != null && index.toSet().length != index.length) {
      bad('user_playlists');
    }
    result.hasPlaylistIndex = index != null || enhanced != null;
    for (final p in enhanced ?? <Playlist>[]) {
      if (result.playlists.containsKey(p.id)) bad('user_playlists_enhanced');
      result.playlists[p.id] = p;
    }
    for (final key in data.keys) {
      if (key.startsWith('playlist_info_')) {
        final suffix = id(key.substring('playlist_info_'.length));
        final p = checked(key, () => playlist(unpack(key), expectedId: suffix));
        final previous = result.playlists[p.id];
        if (previous != null &&
            (previous.name != p.name || previous.songCount != p.songCount)) {
          bad('歌单详情不一致');
        }
        result.playlists.putIfAbsent(p.id, () => p);
      } else if (key.startsWith('playlist_songs_')) {
        final suffix = id(key.substring('playlist_songs_'.length));
        result.songs[suffix] = list(key, song) ?? bad(key);
      }
    }
    if (index != null &&
        enhanced != null &&
        (index.length != result.playlists.length ||
            !index.toSet().containsAll(result.playlists.keys))) {
      bad('歌单索引不一致');
    }
    if ((index ?? <String>[]).any((id) => !result.playlists.containsKey(id)) ||
        result.songs.keys.any((id) => !result.playlists.containsKey(id))) {
      bad('歌单索引或详情');
    }
    return result;
  }
}
