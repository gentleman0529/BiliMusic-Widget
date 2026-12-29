import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/features/settings/logic/data_migration_helper.dart';
import 'package:bilimusic/features/settings/ui/data_migration_page.dart';
import 'package:bilimusic/features/settings/ui/backup_import_dialog.dart';

class _Fixture extends DataMigrationHelper {
  _Fixture() : super(playlistService: PlaylistService());
  final backup = <String, dynamic>{
    'backup_format': 'bilimusic',
    'backup_version': 2,
    'settings': {'version_code': 80},
    'exported_at': '2026-12-25T12:00:00Z',
    'favorites': '[{"id":"BV1","cid":"1"}]',
    'current_queue': '[]',
    'play_history': '[]',
    'user_playlists': '[]',
    'custom_tags': '[]',
    'kv': '{}',
    'cookies': null,
  };
  final calls = <(BackupImportMode, bool)>[];
  @override
  Future<PickedBackup?> pickBackupFile() async => PickedBackup(
    data: backup,
    compatibility: DataMigrationHelper.checkCompatibility(backup),
  );
  @override
  Future<void> restore(
    Map<String, dynamic> data, {
    BackupImportMode mode = BackupImportMode.merge,
    bool importLogin = false,
  }) async {
    calls.add((mode, importLogin));
  }
}

void main() {
  testWidgets('数据迁移入口先预览，取消不写入；合并默认不导入账号', (tester) async {
    final helper = _Fixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dataMigrationHelperProvider.overrideWithValue(helper)],
        child: const MaterialApp(home: DataMigrationPage()),
      ),
    );
    final button = find.widgetWithText(ElevatedButton, '导入数据');
    await tester.ensureVisible(button);
    await tester.tap(button);
    // The underlying page shows a progress indicator throughout file picking
    // and confirmation; settle only the dialog's finite transition.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('歌单 0 个'), findsOneWidget);
    expect(find.textContaining('2026-12-25'), findsOneWidget);
    expect(find.text('同时覆盖登录状态'), findsNothing);
    await tester.tap(find.text('覆盖'));
    await tester.pumpAndSettleBounded();
    expect(find.text('确认覆盖'), findsOneWidget);
    final account = tester.widget<CheckboxListTile>(
      find.descendant(
        of: find.byType(BackupImportDialog),
        matching: find.byType(CheckboxListTile),
      ),
    );
    expect(account.value, false);
    expect(find.textContaining('同时退出本机账号'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettleBounded();
    expect(helper.calls, isEmpty);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettleBounded();
    await tester.tap(find.text('确认合并'));
    await tester.pumpAndSettleBounded();
    expect(helper.calls, [(BackupImportMode.merge, false)]);
    expect(find.textContaining('曲库已合并'), findsOneWidget);
    expect(find.text('立即重启'), findsNothing);
  });
}

extension _DialogTransition on WidgetTester {
  Future<void> pumpAndSettleBounded() async {
    await pump();
    await pump(const Duration(milliseconds: 600));
    await pump();
  }
}
