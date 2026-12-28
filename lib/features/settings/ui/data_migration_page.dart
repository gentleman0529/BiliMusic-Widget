import 'package:bilimusic/shared/ui/overlay/bm_dialog.dart';
import 'package:bilimusic/shared/widgets/auto_appbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:restart_app/restart_app.dart';

import '../../../app/app_providers.dart';
import '../logic/data_migration_helper.dart';

final dataMigrationHelperProvider = Provider<DataMigrationHelper>(
  (ref) =>
      DataMigrationHelper(playlistService: ref.watch(playlistServiceProvider)),
);

class DataMigrationPage extends ConsumerStatefulWidget {
  const DataMigrationPage({super.key});

  @override
  ConsumerState<DataMigrationPage> createState() => _DataMigrationPageState();
}

class _DataMigrationPageState extends ConsumerState<DataMigrationPage> {
  late final DataMigrationHelper _helper;

  bool _isExporting = false;
  bool _isImporting = false;
  String _statusMessage = '';
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _helper = ref.read(dataMigrationHelperProvider);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AutoAppBar.generateAppBar(context: context, title: '数据迁移'),
      backgroundColor: Colors.transparent,
      body: SingleChildScrollView(
        // 给竖屏浮动的迷你播放器 / Dock 让位；横屏该值即底部安全区。
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '数据迁移向导',
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                '导出或导入您的应用数据',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 32),

              // 数据说明
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '迁移的数据包括：',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      const BulletPoint(text: '用户设置（外观、播放、音效与音频输出等）'),
                      const BulletPoint(text: '播放历史与收藏列表'),
                      const BulletPoint(text: '用户创建的播放列表与自定义标签'),
                      const BulletPoint(text: '当前播放队列'),
                      const BulletPoint(text: '音量与 DSP 音效配置'),
                      const BulletPoint(text: '口味画像（KV Cache）与收藏夹同步状态'),
                      const BulletPoint(text: '登录 Cookie 与 refresh token'),
                      const SizedBox(height: 16),
                      Text(
                        '注意：缓存数据、离线音频不会被迁移',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // 导出数据
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '导出数据',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text('将所有应用数据导出为一个文件，以便在其他设备上导入'),
                      const SizedBox(height: 16),
                      Center(
                        child: ElevatedButton.icon(
                          onPressed: _isExporting ? null : _exportData,
                          icon: const Icon(Icons.upload_file),
                          label: const Text('导出数据'),
                        ),
                      ),
                      if (_isExporting) ...[
                        const SizedBox(height: 16),
                        const Center(child: CircularProgressIndicator()),
                      ],
                      if (_statusMessage.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Center(
                          child: Text(
                            _statusMessage,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: _statusIsError
                                  ? Theme.of(context).colorScheme.error
                                  : _statusMessage.contains('成功')
                                  ? Colors.green
                                  : Theme.of(context).hintColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // 导入数据
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '导入数据',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text('从之前导出的数据文件导入应用数据'),
                      const SizedBox(height: 16),
                      Center(
                        child: ElevatedButton.icon(
                          onPressed: _isImporting ? null : _importData,
                          icon: const Icon(Icons.download),
                          label: const Text('导入数据'),
                        ),
                      ),
                      if (_isImporting) ...[
                        const SizedBox(height: 16),
                        const Center(child: CircularProgressIndicator()),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // 注意事项
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.info,
                            color: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '注意事项',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      BulletPoint(
                        text: '导入前会显示备份概况，默认合并曲库，不覆盖登录和设置',
                        textColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                      ),
                      BulletPoint(
                        text: '导入完成后建议重启应用以确保所有设置生效',
                        textColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                      ),
                      BulletPoint(
                        text: '导出的文件可能包含登录凭据，请勿公开或发送给他人',
                        textColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 导出 ──────────────────────────────────────────────────────────────

  Future<void> _exportData() async {
    if (_isExporting) return;
    setState(() {
      _isExporting = true;
      _statusIsError = false;
      _statusMessage = '正在导出数据...';
    });

    try {
      final path = await _helper.exportToFile();
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _statusMessage = path == null ? '导出已取消' : '导出成功！文件已保存到：$path';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _statusIsError = true;
        _statusMessage = '导出失败: $e';
      });
    }
  }

  // ── 导入 ──────────────────────────────────────────────────────────────

  Future<void> _importData() async {
    if (_isImporting) return;
    setState(() => _isImporting = true);

    try {
      final backup = await _helper.pickBackupFile();
      if (backup == null) {
        _showMessage('已取消导入');
        return;
      }
      if (!mounted) return;

      final options = await showBmDialog<({BackupImportMode mode, bool login})>(
        context: context,
        builder: (_) => BackupImportDialog(backup: backup),
      );
      if (!mounted) return;
      if (options == null) {
        _showMessage('已取消导入');
        return;
      }

      await _helper.restore(
        backup.data,
        mode: options.mode,
        importLogin: options.login,
      );
      if (!mounted) return;
      if (options.login) {
        await Restart.restartApp(mode: RestartMode.process);
        if (mounted) _showMessage('已导入，请重新打开应用以切换登录状态');
      } else {
        await _showRestartDialog();
      }
    } on DataMigrationFormatException catch (e) {
      _showMessage('文件无法识别: ${e.message}');
    } catch (e) {
      _showMessage('导入失败: $e');
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<void> _showRestartDialog() async {
    final shouldRestart = await showBmDialog<bool>(
      context: context,
      builder: (dialogContext) => BmDialog(
        title: '导入成功',
        message: '数据导入完成，建议重启应用以确保所有设置生效。是否现在重启？',
        actions: [
          BmDialogAction(
            label: '稍后重启',
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          BmDialogAction(
            label: '立即重启',
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );

    if (shouldRestart == true) {
      await Restart.restartApp(mode: RestartMode.process);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Preview is read-only. Dismissing the dialog performs no writes.
class BackupImportDialog extends StatefulWidget {
  const BackupImportDialog({required this.backup, super.key});
  final PickedBackup backup;
  @override
  State<BackupImportDialog> createState() => _BackupImportDialogState();
}

class _BackupImportDialogState extends State<BackupImportDialog> {
  late final preview = widget.backup.preview;
  bool replace = false;
  bool login = false;
  @override
  Widget build(BuildContext context) {
    final library = preview.library;
    final time = preview.exportedAt?.toLocal().toString().split('.').first;
    final compat = widget.backup.compatibility;
    return BmDialog(
      title: '导入预览',
      destructive: replace,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('备份时间：${time ?? '旧备份未记录'}'),
          Text(
            '歌单 ${library.playlists.length} 个 · 收藏 ${library.favorites?.length ?? 0} 首',
          ),
          if (compat.missingVersion || compat.newerThanApp)
            const Text('备份版本与本机不同或未注明，请核对来源。'),
          const Divider(),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('覆盖本机数据'),
            subtitle: Text(
              replace
                  ? '替换曲库、设置与播放队列。'
                  : library.canReplace
                  ? '默认合并：只补充曲库，保留本机设置、登录和队列。'
                  : '此备份不完整，只能合并；不会删除本机内容。',
            ),
            value: replace,
            onChanged: library.canReplace
                ? (value) => setState(() {
                    replace = value;
                    if (!value) login = false;
                  })
                : null,
          ),
          if (replace && widget.backup.data.containsKey('cookies'))
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('同时覆盖登录状态'),
              subtitle: Text(
                preview.signedIn ? '使用备份账号，导入后重新启动。' : '备份未登录；勾选将退出本机账号并重新启动。',
              ),
              value: login,
              onChanged: (value) => setState(() => login = value ?? false),
            ),
        ],
      ),
      actions: [
        BmDialogAction(label: '取消', onPressed: () => Navigator.pop(context)),
        BmDialogAction(
          label: replace ? '确认覆盖' : '合并曲库',
          onPressed: () => Navigator.pop(context, (
            mode: replace ? BackupImportMode.replace : BackupImportMode.merge,
            login: login,
          )),
        ),
      ],
    );
  }
}

class BulletPoint extends StatelessWidget {
  final String text;
  final Color? textColor;

  const BulletPoint({super.key, required this.text, this.textColor});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('• ', style: TextStyle(color: textColor)),
          Expanded(
            child: Text(text, style: TextStyle(color: textColor)),
          ),
        ],
      ),
    );
  }
}
