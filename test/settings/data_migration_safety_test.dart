import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:bilimusic/core/storage/database.dart';
import 'package:bilimusic/core/storage/import_journal.dart';
import 'package:bilimusic/core/storage/imported_login.dart';
import 'package:bilimusic/core/network/passport_store.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/features/playlist/playback_bookmarks.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/features/settings/logic/data_migration_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory temp, oldCwd;
  late PlaylistService service;
  late DataMigrationHelper helper;
  late String localId;
  final local = Music.fromJson({'id': 'local', 'cid': '1'});
  final other = Music.fromJson({'id': 'other', 'cid': '2'});
  late Map<String, dynamic> incoming;
  setUp(() async {
    oldCwd = Directory.current;
    temp = await Directory.systemTemp.createTemp('bilimusic-import-');
    Directory.current = temp;
    await databaseFactory.setDatabasesPath(temp.path);
    SharedPreferences.setMockInitialValues({
      'theme': 'local-theme',
      'cookies': '{"SESSDATA":"local"}',
      'login_time': '100',
      PassportStore.prefsKey: '{"version":1,"refresh_token":"local"}',
      'cached_user_info': 'old-cache',
    });
    service = PlaylistService();
    await service.initialize();
    helper = DataMigrationHelper(playlistService: service);
    final pl = await service.createPlaylist(name: 'original');
    localId = pl.id;
    await service.addSongToUserPlaylist(localId, local);
    await service.addToFavorites(local);
    await service.addToPlaylist(local);
    await service.bookmarks.save(
      PlaybackBookmark(
        id: local.id,
        cid: local.cid,
        playlistId: localId,
        position: const Duration(seconds: 43),
      ),
    );
    incoming = await helper.buildExportData();
    incoming['settings'] = {'theme': 'backup-theme'};
    incoming['favorites'] = jsonEncode([other.toJson()]);
    incoming['current_queue'] = jsonEncode([other.toJson()]);
    incoming['playlist_songs_$localId'] = jsonEncode([other.toJson()]);
    incoming['cookies'] = null;
    incoming['refresh_token'] = null;
    incoming['login_time'] = null;
  });
  tearDown(() async {
    await AppDatabase.instance.close();
    Directory.current = oldCwd;
    await temp.delete(recursive: true);
  });
  Future<PlaylistService> reopen() async {
    await AppDatabase.instance.close();
    final next = PlaylistService();
    await next.initialize();
    return next;
  }

  Future<void> expectOriginal(PlaylistService s) async {
    expect(s.favoritesSnapshot.map((m) => m.id), ['local']);
    expect((await s.loadPlaylistSongs(localId)).map((m) => m.id), ['local']);
    expect(s.currentPlaylist.value.map((m) => m.id), ['local']);
    expect(s.bookmarks.current?.position, const Duration(seconds: 43));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme'), 'local-theme');
    expect(prefs.getString('cookies'), contains('local'));
    expect(prefs.getString(PassportStore.prefsKey), contains('local'));
    expect(prefs.getString('cached_user_info'), 'old-cache');
    expect(prefs.containsKey(ImportedLogin.key), false);
  }

  test('settings-only JSON, truncated backups and nested corruption make zero changes', () async {
    for (final bad in [
      {
        'settings': {'theme': 'alien'},
      },
      {...incoming}..remove('favorites'),
      {...incoming, 'playlist_songs_$localId': '[]'},
      {...incoming, 'favorites': '[{"id":""}]'},
      {...incoming, 'favorites': '{broken'},
      {
        ...incoming,
        'playlist_songs_$localId': jsonEncode([
          {'id': 'fine'},
          false,
        ]),
      },
    ]) {
      await expectLater(
        helper.restore(bad, mode: BackupImportMode.replace),
        throwsA(isA<DataMigrationFormatException>()),
      );
    }
    await expectOriginal(await reopen());
  });
  test('默认导出不含账号，手动选择后登录状态和同步记录一起切换', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('fav_import_records', '[]');
    final redacted = await helper.buildExportData();
    final full = await helper.buildExportData(includeLogin: true);
    for (final key in [
      'cookies',
      'login_time',
      'refresh_token',
      'fav_import_records',
    ]) {
      expect(redacted.containsKey(key), isFalse, reason: key);
      expect(full[key], isNotNull, reason: key);
    }
    await prefs.setString('cookies', '{"SESSDATA":"second"}');
    await prefs.setString('fav_import_records', 'second-record');
    await prefs.setString('recommendations_cache', 'old');
    await helper.restore(full, mode: BackupImportMode.replace);
    await ImportedLogin.activate(prefs);
    expect(prefs.getString('fav_import_records'), 'second-record');
    await helper.restore(
      full,
      mode: BackupImportMode.replace,
      importLogin: true,
    );
    expect(prefs.getString('cookies'), contains('second'));
    expect(prefs.getString('fav_import_records'), 'second-record');
    await ImportedLogin.activate(prefs);
    expect(prefs.getString('cookies'), contains('local'));
    expect(prefs.getString('fav_import_records'), '[]');
    expect(prefs.containsKey('recommendations_cache'), isFalse);
    expect(prefs.containsKey('cached_user_info'), isFalse);
  });

  test('更高数据版本只允许合并，不能切换账号或覆盖曲库', () async {
    incoming['settings'] = {'version_code': 999999};
    await expectLater(
      helper.restore(incoming, mode: BackupImportMode.replace),
      throwsA(isA<DataMigrationFormatException>()),
    );
    await expectLater(
      helper.restore(incoming, importLogin: true),
      throwsA(isA<DataMigrationFormatException>()),
    );
    await expectOriginal(service);
    await helper.restore(incoming);
    expect(service.favoritesSnapshot.map((m) => m.id), ['local', 'other']);
  });

  test('default merge is idempotent and preserves local metadata, login and position', () async {
    await helper.restore(incoming);
    await helper.restore(incoming);
    final s = await reopen();
    expect(s.favoritesSnapshot.map((m) => m.id), ['local', 'other']);
    expect((await s.loadPlaylistSongs(localId)).map((m) => m.id), [
      'local',
      'other',
    ]);
    expect(
      s.userPlaylists.value.where((p) => p.id == localId).single.songCount,
      2,
    );
    expect(s.currentPlaylist.value.map((m) => m.id), ['local']);
    expect(s.bookmarks.current?.position, const Duration(seconds: 43));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme'), 'local-theme');
    expect(prefs.getString('cookies'), contains('local'));
    expect(prefs.containsKey(ImportedLogin.key), false);
  });
  test(
    'database abort after preferences writes rolls back both stores',
    () async {
      final db = await AppDatabase.instance.database;
      await db.execute(
        """CREATE TRIGGER fail_import BEFORE INSERT ON favorite
      WHEN NEW.music_id = 'other' BEGIN SELECT RAISE(ABORT, 'forced failure'); END""",
      );
      await expectLater(
        helper.restore(
          incoming,
          mode: BackupImportMode.replace,
          importLogin: true,
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectOriginal(await reopen());
    },
  );
  test('replace keeps login unless opted in; signed-out choice removes every credential on boot', () async {
    final prefs = await SharedPreferences.getInstance();
    await helper.restore(incoming, mode: BackupImportMode.replace);
    await ImportedLogin.activate(prefs);
    expect(prefs.getString('cookies'), contains('local'));
    expect(prefs.getString('theme'), 'backup-theme');
    expect(service.favoritesSnapshot.map((m) => m.id), ['other']);
    await helper.restore(
      incoming,
      mode: BackupImportMode.replace,
      importLogin: true,
    );
    // Old process may still save auth state during teardown.
    await prefs.setString('cookies', 'late-old-login');
    await ImportedLogin.activate(prefs);
    for (final key in [
      'cookies',
      'login_time',
      PassportStore.prefsKey,
      'cached_user_info',
      ImportedLogin.key,
    ]) {
      expect(prefs.containsKey(key), false, reason: key);
    }
  });
  test('clear-all removes the refresh token, cookie, time and user cache across restart', () async {
    final prefs = await SharedPreferences.getInstance();
    await ImportedLogin.clearForReset(prefs);
    for (final key in [
      'cookies',
      'login_time',
      PassportStore.prefsKey,
      'cached_user_info',
    ]) {
      expect(prefs.containsKey(key), false, reason: key);
    }
    await prefs.setString(PassportStore.prefsKey, 'late');
    await prefs.setString('cookies', 'late');
    await ImportedLogin.activate(prefs);
    expect(prefs.containsKey(PassportStore.prefsKey), false);
    expect(prefs.containsKey('cookies'), false);
    expect(prefs.getString('theme'), 'local-theme');
  });

  test('interrupted preference writes are undone at startup; committed ones survive', () async {
    final prefs = await SharedPreferences.getInstance();
    await ImportJournal.begin(prefs, ['theme', 'login_time']);
    await prefs.setString('theme', 'partial');
    await prefs.remove('login_time');
    await AppDatabase.instance.close();
    await ImportJournal.recover(prefs);
    expect(prefs.getString('theme'), 'local-theme');
    expect(prefs.getString('login_time'), '100');

    final id = await ImportJournal.begin(prefs, ['theme']);
    await prefs.setString('theme', 'committed');
    final db = await AppDatabase.instance.database;
    await db.transaction((txn) => ImportJournal.commit(txn, id));
    await AppDatabase.instance.close();
    await ImportJournal.recover(prefs);
    expect(prefs.getString('theme'), 'committed');
  });
}
