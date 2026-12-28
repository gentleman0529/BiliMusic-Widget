import 'package:bilimusic/features/playlist/library_backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('legacy encoded/structured collection handling', () {
    final library = LibraryBackup.parse({
      'current_queue': '[]',
      'play_history': '[{"id":"played"}]',
      'favorites': [
        {'id': 'fav', 'cid': '2'},
      ],
      'user_playlists': '["P"]',
      'playlist_info_P': '{"name":"local"}',
      'playlist_songs_P': '[{"id":"one"}]',
      'kv': '{"a":"true"}',
    });
    expect(library.canReplace, true);
    expect(library.playlists['P']?.name, 'local');
    expect(library.favorites?.single.key, 'fav_2');
    expect(library.songs['P']?.single.id, 'one');
    expect(library.kv, {'a': 'true'});
  });
  test('malformed nested lists and detached songs fail', () {
    for (final body in [
      {'favorites': '['},
      {'favorites': '[{}]'},
      {'user_playlists': '["p"]'},
      {'playlist_songs_orphan': '[]'},
      {'custom_tags': '[{}]'},
      {'kv': '{"a":{}}'},
    ]) {
      expect(() => LibraryBackup.parse(body), throwsFormatException);
    }
  });
}
