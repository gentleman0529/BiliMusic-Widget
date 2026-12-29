import 'package:bilimusic/features/settings/logic/data_migration_helper.dart';
import 'package:bilimusic/features/settings/settings_manager.dart';
import 'package:bilimusic/features/settings/ui/backup_import_dialog.dart';
import 'package:bilimusic/shared/ui/overlay/bm_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 与应用导出的格式一致，列表分区各自编码为 JSON 字符串。
Map<String, dynamic> _backup() => {
  'backup_format': DataMigrationHelper.format,
  'backup_version': DataMigrationHelper.formatVersion,
  'settings': {
    SettingsManager.KEY_VERSION_CODE: SettingsManager.DEFAULT_VERSION_CODE,
  },
  'exported_at': '2026-01-02T03:04:05',
  'cookies': '{"SESSDATA":"test-only"}',
  'user_playlists': '["mix","favorites"]',
  'user_playlists_enhanced':
      '[{"id":"mix","name":"歌单","songCount":1},'
      '{"id":"favorites","name":"收藏","isDefault":true}]',
  'playlist_songs_mix': '[{"id":"BV1"}]',
  'playlist_songs_favorites': '[]',
  'favorites': '[{"id":"BV1"},{"id":"BV2"}]',
  'play_history': '[]',
  'current_queue': '[{"id":"BV1"},{"id":"BV2"},{"id":"BV3"}]',
  'custom_tags': '[]',
  'kv': '{}',
};

void main() {
  late Future<ImportChoice?> result;

  Future<void> open(
    WidgetTester tester,
    Map<String, dynamic> data, {
    Size size = const Size(320, 568),
  }) async {
    final backup = PickedBackup(
      data: data,
      compatibility: DataMigrationHelper.checkCompatibility(data),
    );
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    result = showBmDialog<ImportChoice>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => BackupImportDialog(backup: backup),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('确认合并').hitTestable(), findsOneWidget);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('窄屏预览显示时间和各项数量，默认合并且保留本机登录', (tester) async {
    await open(tester, _backup());
    expect(find.text('备份于 2026-01-02 03:04'), findsOneWidget);
    for (final label in ['歌单 1 个', '收藏 2 首', '历史 0 首', '队列 3 首']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.textContaining('test-only'), findsNothing);
    await tap(tester, '确认合并');
    expect(await result, (merge: true, importCredentials: false));
  });

  testWidgets('横屏可滚动选择覆盖，账号信息需单独勾选', (tester) async {
    await open(tester, _backup(), size: const Size(640, 320));
    await tap(tester, '覆盖');
    expect(find.textContaining('空列表也会覆盖原内容'), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await tap(tester, '同时替换本机登录信息');
    expect(find.text('确认覆盖').hitTestable(), findsOneWidget);
    await tap(tester, '确认覆盖');
    expect(await result, (merge: false, importCredentials: true));
  });

  testWidgets('没有账号字段时不提供登录选项，覆盖也保留本机账号', (tester) async {
    await open(tester, _backup()..remove('cookies'));
    expect(find.byType(CheckboxListTile), findsNothing);
    await tap(tester, '覆盖');
    expect(find.textContaining('此备份未包含账号信息'), findsOneWidget);
    await tap(tester, '确认覆盖');
    expect(await result, (merge: false, importCredentials: false));
  });

  testWidgets('未登录备份提示退出风险，已勾选仍可取消整个导入', (tester) async {
    await open(tester, _backup()..['cookies'] = null);
    await tap(tester, '覆盖');
    expect(find.textContaining('勾选后清除本机登录信息'), findsOneWidget);
    await tap(tester, '同时退出本机账号');
    expect(tester.widget<BmDialog>(find.byType(BmDialog)).destructive, isTrue);
    await tap(tester, '取消');
    expect(await result, isNull);
  });

  testWidgets('旧备份缺少分区时只显示已有列表，禁止覆盖', (tester) async {
    await open(tester, {'favorites': '[{"id":"BV1"}]', 'play_history': '[]'});
    expect(find.text('备份时间未知'), findsOneWidget);
    expect(find.text('收藏 1 首'), findsOneWidget);
    expect(find.textContaining('旧备份缺少部分列表'), findsOneWidget);
    expect(find.text('覆盖'), findsNothing);
    await tap(tester, '确认合并');
    expect(await result, (merge: true, importCredentials: false));
  });

  testWidgets('高版本数据即使列表齐全也只允许合并', (tester) async {
    final data = _backup()
      ..['settings'] = {
        SettingsManager.KEY_VERSION_CODE:
            SettingsManager.DEFAULT_VERSION_CODE + 1,
      };
    await open(tester, data);
    expect(find.textContaining('备份来自更高版本'), findsOneWidget);
    expect(find.text('覆盖'), findsNothing);
    await tap(tester, '取消');
    expect(await result, isNull);
  });
}
