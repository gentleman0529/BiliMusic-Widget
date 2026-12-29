import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bilimusic/core/network/passport_store.dart';
import 'package:bilimusic/core/network/bili_cookie.dart';
import 'package:bilimusic/core/storage/import_journal.dart';
import 'package:bilimusic/core/storage/imported_login.dart';
import 'package:bilimusic/features/playlist/library_backup.dart';
import 'package:bilimusic/features/fav_sync/models/fav_import_record.dart';
import 'package:bilimusic/features/player/logic/effects_codec.dart';
import 'package:bilimusic/features/fav_sync/fav_sync_manager.dart';
import 'package:bilimusic/features/player/logic/audio_effects_service.dart';
import 'package:bilimusic/features/player/logic/dual_audio_service.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/features/settings/settings_manager.dart';
import 'package:bilimusic/shared/utils/platform_helper.dart';

/// 数据迁移的导出 / 导入逻辑。
///
/// 页面只负责按钮状态与弹窗；备份文件的组装、解析、版本判断、
/// SharedPreferences 与数据库写入都在这里。
class DataMigrationHelper {
  DataMigrationHelper({required this.playlistService});

  final PlaylistService playlistService;

  static const String format = 'bilimusic';
  static const int formatVersion = 2;

  static const String _formatKey = 'backup_format';
  static const String _formatVersionKey = 'backup_version';
  static const String _cookiesKey = 'cookies';
  static const String _loginTimeKey = 'login_time';

  /// 备份里允许导出 / 导入的设置项及其默认值。
  ///
  /// 显式列成白名单：导入文件不能往 SharedPreferences 里写任意键。
  /// `SettingsManager` 新增设置项时同步补到这里。
  static final Map<String, Object> _settingDefaults = {
    SettingsManager.KEY_NOTIFICATIONS_ENABLED:
        SettingsManager.DEFAULT_NOTIFICATIONS_ENABLED,
    SettingsManager.KEY_APPEARANCE: SettingsManager.DEFAULT_APPEARANCE,
    SettingsManager.KEY_THEME: SettingsManager.DEFAULT_THEME,
    SettingsManager.KEY_AUTO_PLAY_NEXT: SettingsManager.DEFAULT_AUTO_PLAY_NEXT,
    SettingsManager.KEY_ALWAYS_SHOW_MINI_PLAYER:
        SettingsManager.DEFAULT_ALWAYS_SHOW_MINI_PLAYER,
    SettingsManager.KEY_SHOW_LYRICS: SettingsManager.DEFAULT_SHOW_LYRICS,
    SettingsManager.KEY_FLUID_BACKGROUND:
        SettingsManager.DEFAULT_FLUID_BACKGROUND,
    SettingsManager.KEY_BLUR_EFFECT: SettingsManager.DEFAULT_BLUR_EFFECT,
    SettingsManager.KEY_AUDIO_QUALITY: SettingsManager.DEFAULT_AUDIO_QUALITY,
    SettingsManager.KEY_VERSION_CODE: SettingsManager.DEFAULT_VERSION_CODE,
    SettingsManager.KEY_AUDIO_OUTPUT_DISCLAIMER:
        SettingsManager.DEFAULT_AUDIO_OUTPUT_DISCLAIMER,
    SettingsManager.KEY_AUDIO_DELAY_MS: SettingsManager.DEFAULT_AUDIO_DELAY_MS,
    SettingsManager.KEY_AUDIO_EXCLUSIVE:
        SettingsManager.DEFAULT_AUDIO_EXCLUSIVE,
    SettingsManager.KEY_AUDIO_SAMPLERATE:
        SettingsManager.DEFAULT_AUDIO_SAMPLERATE,
    SettingsManager.KEY_AUDIO_DEVICE: SettingsManager.DEFAULT_AUDIO_DEVICE,
    SettingsManager.KEY_CROSSFADE_ENABLED:
        SettingsManager.DEFAULT_CROSSFADE_ENABLED,
    SettingsManager.KEY_CROSSFADE_DURATION:
        SettingsManager.DEFAULT_CROSSFADE_DURATION,
    SettingsManager.KEY_CROSSFADE_AUTO: SettingsManager.DEFAULT_CROSSFADE_AUTO,
    SettingsManager.KEY_PRELOAD_SECONDS:
        SettingsManager.DEFAULT_PRELOAD_SECONDS,
    SettingsManager.KEY_ROAM_STYLE: SettingsManager.DEFAULT_ROAM_STYLE.name,
    SettingsManager.KEY_ROAM_REFILL_THRESHOLD:
        SettingsManager.DEFAULT_ROAM_REFILL_THRESHOLD,
    SettingsManager.KEY_CLOSE_BEHAVIOR: SettingsManager.DEFAULT_CLOSE_BEHAVIOR,
    SettingsManager.KEY_TITLE_META_FILTER:
        SettingsManager.DEFAULT_TITLE_META_FILTER,
    SettingsManager.KEY_TITLE_FILTER_RULES:
        SettingsManager.DEFAULT_TITLE_FILTER_RULES,
    SettingsManager.KEY_MUSIC_CACHE_LIMIT_MB:
        SettingsManager.DEFAULT_MUSIC_CACHE_LIMIT_MB,
    SettingsManager.KEY_IMAGE_CACHE_LIMIT_MB:
        SettingsManager.DEFAULT_IMAGE_CACHE_LIMIT_MB,
  };

  /// 旧备份里的设置键名 → 当前键名。
  static const Map<String, String> _legacySettingKeys = {
    'theme_mode': SettingsManager.KEY_APPEARANCE,
    'theme_color': SettingsManager.KEY_THEME,
  };

  // ── 导出 ──────────────────────────────────────────────────────────────

  /// 组装一份完整备份。列表 / 歌单 / 队列 / 标签由 [PlaylistService] 提供。
  Future<Map<String, dynamic>> buildExportData({
    bool includeLogin = false,
  }) async {
    await playlistService.initialize();
    final prefs = await SharedPreferences.getInstance();
    final playlistData = await playlistService.exportForBackup();

    return <String, dynamic>{
      _formatKey: format,
      _formatVersionKey: formatVersion,
      'exported_at': DateTime.now().toIso8601String(),
      'settings': _exportSettings(prefs),
      if (includeLogin) _cookiesKey: prefs.getString(_cookiesKey),
      if (includeLogin) _loginTimeKey: prefs.getString(_loginTimeKey),
      if (includeLogin)
        'refresh_token': prefs.getString(PassportStore.prefsKey),
      'player_volume': prefs.getDouble(DualAudioService.KEY_VOLUME),
      'audio_effects': prefs.getString(AudioEffectsService.prefsKey),
      if (includeLogin)
        'fav_import_records': prefs.getString(FavSyncManager.prefsKey),
      ...playlistData,
    };
  }

  /// 导出并让用户选择保存位置。取消返回 null。
  Future<String?> exportToFile({bool includeLogin = false}) async {
    final data = await buildExportData(includeLogin: includeLogin);
    final content = jsonEncode(data);
    return _saveJsonFile(
      bytes: utf8.encode(content),
      fileName: 'bilimusic_data_${DateTime.now().millisecondsSinceEpoch}.json',
    );
  }

  Map<String, dynamic> _exportSettings(SharedPreferences prefs) {
    final settings = <String, dynamic>{};
    _settingDefaults.forEach((key, fallback) {
      settings[key] = _readSetting(prefs, key, fallback);
    });
    return settings;
  }

  Object _readSetting(SharedPreferences prefs, String key, Object fallback) {
    if (fallback is bool) return prefs.getBool(key) ?? fallback;
    if (fallback is int) return prefs.getInt(key) ?? fallback;
    if (fallback is double) return prefs.getDouble(key) ?? fallback;
    if (fallback is String) return prefs.getString(key) ?? fallback;
    return prefs.get(key) ?? fallback;
  }

  // ── 导入 ──────────────────────────────────────────────────────────────

  /// 让用户选择文件并解析。取消返回 null；文件结构错误抛
  /// [DataMigrationFormatException]。
  Future<PickedBackup?> pickBackupFile() async {
    final content = await _pickJsonFile();
    if (content == null) return null;
    final data = decode(content);
    return PickedBackup(data: data, compatibility: checkCompatibility(data));
  }

  /// Only one import may own the cross-store undo journal at a time.
  static bool _restoring = false;

  Future<void> restore(
    Map<String, dynamic> data, {
    BackupImportMode mode = BackupImportMode.merge,
    bool importLogin = false,
  }) async {
    if (_restoring) throw StateError('另一项导入正在进行');
    _restoring = true;
    try {
      final preview = inspect(data);
      final replace = mode == BackupImportMode.replace;
      if (replace &&
          (!preview.library.canReplace ||
              checkCompatibility(data).newerThanApp)) {
        throw const DataMigrationFormatException('备份不完整或来自更高版本，只能合并');
      }
      if (importLogin && (!replace || !data.containsKey(_cookiesKey))) {
        throw const DataMigrationFormatException('本次导入不能覆盖登录状态');
      }

      await playlistService.initialize();
      final prefs = await SharedPreferences.getInstance();
      await ImportJournal.recover(prefs);
      final writes = <String, Object?>{};
      if (replace) {
        final settings = data['settings'] as Map?;
        settings?.forEach((rawKey, value) {
          final key = _legacySettingKeys[rawKey] ?? rawKey;
          final fallback = _settingDefaults[key];
          if (fallback == null) return;
          writes[key as String] = fallback is int
              ? (value as num).toInt()
              : fallback is double
              ? (value as num).toDouble()
              : value as Object;
        });
        if (data.containsKey('player_volume')) {
          writes[DualAudioService.KEY_VOLUME] = (data['player_volume'] as num?)
              ?.toDouble()
              .clamp(0.0, 1.0);
        }
        if (data.containsKey('audio_effects')) {
          writes[AudioEffectsService.prefsKey] = data['audio_effects'];
        }
        if (importLogin) {
          writes[ImportedLogin.key] = ImportedLogin.stage(
            cookies: preview.signedIn ? data[_cookiesKey] as String? : null,
            syncRecords: preview.signedIn
                ? data['fav_import_records'] as String?
                : null,
            loginTime: preview.signedIn ? data[_loginTimeKey] as String? : null,
            refreshToken: preview.signedIn
                ? data['refresh_token'] as String?
                : null,
          );
        }
      }
      // SQLite retains its original pages until commit. A durable undo record
      // covers preferences changed between this point and that same commit.
      final token = writes.isEmpty
          ? null
          : await ImportJournal.begin(prefs, writes.keys);
      try {
        await ImportJournal.writeValues(prefs, writes);
        await playlistService.applyLibraryBackup(
          preview.library,
          merge: !replace,
          commitId: token,
        );
      } catch (_) {
        if (token != null) await ImportJournal.recover(prefs);
        rethrow;
      }
      if (token != null) {
        try {
          await ImportJournal.discard(prefs);
        } catch (_) {
          // Both stores have committed. The receipt makes the leftover undo
          // record harmless and startup will retry its removal.
          debugPrint('[DataMigrationHelper] 恢复记录将在下次启动时清理');
        }
      }
    } finally {
      _restoring = false;
    }
  }

  /// Both file picker and direct calls run this same preflight.
  static BackupPreview inspect(Map<String, dynamic> data) {
    try {
      Never bad(String key) => throw DataMigrationFormatException('字段 $key 无效');
      final modern = data.containsKey(_formatKey);
      if (modern && data[_formatKey] != format) bad(_formatKey);
      final version = data[_formatVersionKey];
      if (version != null &&
          (version is! int || version < 1 || version > formatVersion)) {
        throw const DataMigrationFormatException('不支持此备份格式版本，请先更新应用');
      }
      final library = LibraryBackup.parse(data);
      // A settings.json, arbitrary JSON object or empty format marker is not
      // a backup. Legacy files must have several independent library fields.
      final signatures = [
        library.favorites != null,
        library.history != null,
        library.hasPlaylistIndex,
        library.playlists.isNotEmpty && library.songs.isNotEmpty,
      ].where((v) => v).length;
      if (signatures < (modern ? 1 : 2)) {
        throw const DataMigrationFormatException('未找到可识别的 BiliMusic 曲库');
      }
      if (modern &&
          version == 2 &&
          (!library.canReplace ||
              library.queue == null ||
              library.tags == null ||
              library.kv == null)) {
        throw const DataMigrationFormatException('备份缺少必要的曲库字段');
      }
      if (modern && version == 2) {
        for (final p in library.playlists.values) {
          if (p.songCount != library.songs[p.id]?.length) {
            throw const DataMigrationFormatException('歌单曲目数量与备份记录不符，请重新导出');
          }
        }
      }
      final settings = data['settings'];
      if (settings != null) {
        if (settings is! Map) bad('settings');
        settings.forEach((key, value) {
          final fallback = _settingDefaults[_legacySettingKeys[key] ?? key];
          if (fallback is bool && value is! bool ||
              fallback is String && value is! String ||
              fallback is num && (value is! num || !value.isFinite) ||
              fallback is int && value is num && value != value.truncate()) {
            bad('settings.$key');
          }
        });
      }
      final volume = data['player_volume'];
      if (volume != null && (volume is! num || !volume.isFinite)) {
        bad('player_volume');
      }
      final rawDate = data['exported_at'];
      DateTime? exportedAt;
      if (rawDate != null) {
        if (rawDate is! String ||
            (exportedAt = DateTime.tryParse(rawDate)) == null) {
          bad('exported_at');
        }
      }
      if (data[_loginTimeKey] != null && data[_loginTimeKey] is! String) {
        bad(_loginTimeKey);
      }
      Object? embedded(String key) {
        final value = data[key];
        if (value == null) return null;
        if (value is! String) bad(key);
        try {
          return jsonDecode(value);
        } catch (_) {
          bad(key);
        }
      }

      final token = embedded('refresh_token');
      if (data['refresh_token'] != null &&
          (token is! Map ||
              !token.containsKey('refresh_token') ||
              (token['refresh_token'] != null &&
                  token['refresh_token'] is! String))) {
        bad('refresh_token');
      }
      final effects = embedded('audio_effects');
      if (data['audio_effects'] != null) {
        if (effects is! Map<String, dynamic>) bad('audio_effects');
        EffectsCodec.decode(effects);
      }
      final sync = embedded('fav_import_records');
      if (data['fav_import_records'] != null) {
        if (sync is! List) bad('fav_import_records');
        for (final entry in sync) {
          final record = FavImportRecord.fromJson(
            entry as Map<String, dynamic>,
          );
          if (record.playlistId.isEmpty || record.folderMediaId <= 0) {
            bad('fav_import_records');
          }
        }
      }

      final rawCookies = data[_cookiesKey];
      var signedIn = false;
      if (rawCookies != null && rawCookies != '') {
        if (rawCookies is! String) bad(_cookiesKey);
        dynamic value;
        try {
          value = jsonDecode(rawCookies);
        } on FormatException {
          value = rawCookies;
        }
        if (value is Map && value.containsKey('cookies')) {
          final entries = value['cookies'];
          if (entries is! List) bad(_cookiesKey);
          for (final entry in entries) {
            final cookie = BiliCookie.fromJson(
              Map<String, dynamic>.from(entry as Map),
            );
            if (cookie == null ||
                cookie.name.isEmpty ||
                cookie.domain.isEmpty) {
              bad(_cookiesKey);
            }
            if (cookie.name == 'SESSDATA' &&
                cookie.value.isNotEmpty &&
                !cookie.isExpiredAt(DateTime.now())) {
              signedIn = true;
            }
          }
        } else if (value is Map) {
          if (value.values.any((v) => v is! String)) bad(_cookiesKey);
          signedIn = (value['SESSDATA'] as String? ?? '').isNotEmpty;
        } else if (value is String) {
          for (final item
              in value
                  .split(';')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)) {
            final sep = item.indexOf('=');
            if (sep < 1 ||
                !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(item.substring(0, sep))) {
              bad(_cookiesKey);
            }
            if (item.substring(0, sep) == 'SESSDATA' && sep + 1 < item.length) {
              signedIn = true;
            }
          }
        } else {
          bad(_cookiesKey);
        }
      }
      return BackupPreview(
        library: library,
        exportedAt: exportedAt,
        signedIn: signedIn,
      );
    } on DataMigrationFormatException {
      rethrow;
    } on FormatException catch (e) {
      // FormatException from jsonDecode may include credentials as its source;
      // never return the raw input in an error message.
      throw DataMigrationFormatException(
        e.message.startsWith('备份字段') ? e.message : '备份数据格式错误',
      );
    } catch (_) {
      throw const DataMigrationFormatException('备份包含无效数据，未导入');
    }
  }

  // ── 解析 / 版本 ───────────────────────────────────────────────────────

  /// 解析备份文件根节点。失败抛 [DataMigrationFormatException]。
  static Map<String, dynamic> decode(String content) {
    Object? raw;
    try {
      raw = jsonDecode(
        content.startsWith('\uFEFF') ? content.substring(1) : content,
      );
    } on FormatException catch (e) {
      throw DataMigrationFormatException('文件不是合法的 JSON：${e.message}');
    }
    if (raw is! Map) {
      throw const DataMigrationFormatException('文件根节点不是对象');
    }
    final data = raw.cast<String, dynamic>();
    inspect(data);
    return data;
  }

  /// 读取备份里的数据版本 / 格式版本，供页面决定是否弹兼容性提示。
  static BackupCompatibility checkCompatibility(Map<String, dynamic> data) {
    final settings = data['settings'];
    final rawVersionCode = settings is Map
        ? settings[SettingsManager.KEY_VERSION_CODE]
        : null;
    final rawFormatVersion = data[_formatVersionKey];

    return BackupCompatibility(
      dataVersionCode: rawVersionCode is num ? rawVersionCode.toInt() : null,
      appVersionCode: SettingsManager.DEFAULT_VERSION_CODE,
      formatVersion: rawFormatVersion is num ? rawFormatVersion.toInt() : null,
    );
  }

  // ── 文件 ──────────────────────────────────────────────────────────────

  Future<String?> _saveJsonFile({
    required List<int> bytes,
    required String fileName,
  }) async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '请选择保存位置:',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: PlatformHelper.isMobile ? Uint8List.fromList(bytes) : null,
    );
    if (path == null) return null;
    if (!PlatformHelper.isMobile) {
      await File(path).writeAsBytes(bytes, flush: true);
    }
    return path;
  }

  Future<String?> _pickJsonFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      dialogTitle: '请选择数据文件',
      withData: PlatformHelper.isMobile,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes != null) return utf8.decode(bytes);
    final path = file.path;
    if (path == null) return null;
    return File(path).readAsString();
  }
}

/// 选择后的备份文件。
class PickedBackup {
  const PickedBackup({required this.data, required this.compatibility});

  final Map<String, dynamic> data;
  final BackupCompatibility compatibility;
  BackupPreview get preview => DataMigrationHelper.inspect(data);
}

/// 备份文件的版本信息。
class BackupCompatibility {
  const BackupCompatibility({
    required this.dataVersionCode,
    required this.appVersionCode,
    required this.formatVersion,
  });

  /// 备份里 `settings.version_code` 的值；旧备份可能没有。
  final int? dataVersionCode;

  /// 当前应用接受的数据版本。
  final int appVersionCode;

  /// 备份文件自身的格式版本；旧备份没有。
  final int? formatVersion;

  bool get missingVersion => dataVersionCode == null;

  bool get newerThanApp =>
      dataVersionCode != null && dataVersionCode! > appVersionCode;

  bool get newerFormat =>
      formatVersion != null &&
      formatVersion! > DataMigrationHelper.formatVersion;

  bool get needsConfirmation => missingVersion || newerThanApp || newerFormat;
}

/// 备份文件不是合法 JSON / 根节点结构错误。
class DataMigrationFormatException implements Exception {
  const DataMigrationFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum BackupImportMode { merge, replace }

class BackupPreview {
  const BackupPreview({
    required this.library,
    required this.exportedAt,
    required this.signedIn,
  });
  final LibraryBackup library;
  final DateTime? exportedAt;
  final bool signedIn;
}
