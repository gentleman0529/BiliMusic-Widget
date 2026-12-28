import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'database.dart';

/// Preferences and SQLite cannot share a transaction. Keep a local undo record
/// for just the affected preference keys. The matching commit ID is written in
/// the *same* SQLite transaction as the collections. On restart SQLite has
/// either rolled the whole change back or kept it; resolve prefs accordingly.
class ImportJournal {
  static const _key = 'bilimusic.import.undo.v1';

  static Future<void> recover([SharedPreferences? existing]) async {
    final prefs = existing ?? await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return;
    final record = jsonDecode(raw) as Map;
    final db = await AppDatabase.instance.database;
    final exists = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='import_receipt'",
    );
    final committed =
        exists.isNotEmpty &&
        (await db.query(
          'import_receipt',
          where: 'id = 1 AND token = ?',
          whereArgs: [record['id']],
          limit: 1,
        )).isNotEmpty;
    if (!committed) {
      await writeValues(
        prefs,
        Map<String, Object?>.from(record['before'] as Map),
      );
    }
    await discard(prefs);
  }

  static Future<String> begin(
    SharedPreferences prefs,
    Iterable<String> keys,
  ) async {
    final random = Random.secure();
    final token = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final before = {for (final key in keys) key: prefs.get(key)};
    if (!await prefs.setString(
      _key,
      jsonEncode({'id': token, 'before': before}),
    )) {
      throw StateError('无法保存导入前的恢复记录');
    }
    return token;
  }

  static Future<void> commit(Transaction txn, String token) async {
    await txn.execute(
      'CREATE TABLE IF NOT EXISTS import_receipt (id INTEGER PRIMARY KEY, token TEXT NOT NULL)',
    );
    await txn.insert('import_receipt', {
      'id': 1,
      'token': token,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> discard(SharedPreferences prefs) async {
    if (!await prefs.remove(_key)) throw StateError('无法清理恢复记录');
  }

  static Future<void> writeValues(
    SharedPreferences prefs,
    Map<String, Object?> values,
  ) async {
    for (final entry in values.entries) {
      final key = entry.key;
      final value = entry.value;
      final ok = switch (value) {
        null => await prefs.remove(key),
        bool v => await prefs.setBool(key, v),
        int v => await prefs.setInt(key, v),
        double v => await prefs.setDouble(key, v),
        String v => await prefs.setString(key, v),
        List v => await prefs.setStringList(key, v.cast<String>()),
        _ => throw StateError('不支持的设置类型'),
      };
      if (!ok) throw StateError('写入本地设置失败');
    }
  }
}
