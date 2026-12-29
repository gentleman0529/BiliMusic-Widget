import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../network/passport_store.dart';

import 'import_journal.dart';

const _syncKey = 'fav_import_records';

/// An old, running networking session can still save its cookies on exit.
/// Stage the explicit login choice until startup, before the network exists.
/// This key is local-only and never included in an export.
class ImportedLogin {
  static const key = 'bilimusic.import.login-on-restart.v1';

  static String stage({
    String? cookies,
    String? loginTime,
    String? refreshToken,
    String? syncRecords,
  }) => jsonEncode({
    'cookies': cookies,
    'login_time': loginTime,
    PassportStore.prefsKey: refreshToken,
    _syncKey: syncRecords,
  });

  /// Destructive reset: remove live persisted keys now and repeat the removal
  /// at next startup in case teardown writes an old network session back.
  static Future<void> clearForReset(SharedPreferences prefs) =>
      ImportJournal.writeValues(prefs, {
        key: stage(),
        'cookies': null,
        'login_time': null,
        PassportStore.prefsKey: null,
        _syncKey: null,
        'cached_user_info': null,
      });

  static Future<void> activate(SharedPreferences prefs) async {
    final raw = prefs.getString(key);
    if (raw == null) return;
    final data = jsonDecode(raw) as Map;
    await ImportJournal.writeValues(prefs, {
      for (final k in ['cookies', 'login_time', PassportStore.prefsKey])
        k: data[k] as String?,
      _syncKey: data[_syncKey] as String?,
      'cached_user_info': null,
      'recommendations_cache': null,
      'guess_you_like_cache': null,
    });
    // If interrupted before this point, replay is idempotent.
    if (!await prefs.remove(key)) throw StateError('无法完成账号状态恢复');
  }
}
