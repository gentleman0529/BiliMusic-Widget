import 'package:bilimusic/shared/ui/overlay/bm_dialog.dart';
import 'package:bilimusic/shared/widgets/auto_appbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:restart_app/restart_app.dart';

import '../../../app/app_providers.dart';
import '../logic/data_migration_helper.dart';
import 'backup_import_dialog.dart';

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

  bool _includeLogin = false;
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
                        '可迁移的数据',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      const BulletPoint(text: '用户设置（外观、播放、音效与音频输出等）'),
                      const BulletPoint(text: '播放历史与收藏列表'),
                      const BulletPoint(text: '用户创建的播放列表与自定义标签'),
                      const BulletPoint(text: '当前播放队列'),
                      const BulletPoint(text: '音量与 DSP 音效配置'),
                      const BulletPoint(text: '听歌偏好和续播进度'),
                      const BulletPoint(text: '登录信息和收藏夹同步记录（可选）'),
                      const SizedBox(height: 16),
                      Text(
                        '缓存和离线音频不会随备份迁移。',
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
                      const Text('将数据保存为一个文件，方便换机时恢复。'),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text('包含登录信息和同步记录'),
                        subtitle: const Text('勾选后备份含有账号凭据，请勿分享文件。'),
                        value: _includeLogin,
                        onChanged: _isExporting || _isImporting
                            ? null
                            : (v) => setState(() => _includeLogin = v ?? false),
                      ),
                      const SizedBox(height: 16),
                      Center(
                        child: ElevatedButton.icon(
                          onPressed: _isExporting || _isImporting
                              ? null
                              : _exportData,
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
                      const Text('选择备份后先核对歌单和收藏数量，再决定合并或覆盖。'),
                      const SizedBox(height: 16),
                      Center(
                        child: ElevatedButton.icon(
                          onPressed: _isImporting || _isExporting
                              ? null
                              : _importData,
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
                        text: '默认合并，覆盖会替换本机数据。',
                        textColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                      ),
                      BulletPoint(
                        text: '合并后可继续听歌，覆盖设置后建议重启应用',
                        textColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                      ),
                      BulletPoint(
                        text: '请妥善保管导出的数据文件',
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
      final path = await _helper.exportToFile(includeLogin: _includeLogin);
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

      final options = await showBmDialog<ImportChoice>(
        context: context,
        builder: (_) => BackupImportDialog(backup: backup),
      );
      if (!mounted) return;
      if (options == null) {
        _showMessage('已取消导入');
        return;
      }

      final player = options.merge ? null : ref.read(playerCoordinatorProvider);
      if (player != null) {
        player.stopRoam();
        await player.stop();
      }
      try {
        await _helper.restore(
          backup.data,
          mode: options.merge
              ? BackupImportMode.merge
              : BackupImportMode.replace,
          importLogin: options.importCredentials,
        );
      } finally {
        player?.restoreSavedPlayback();
      }
      if (!mounted) return;
      if (options.merge) {
        _showMessage('曲库已合并，当前播放队列已保留');
      } else if (options.importCredentials) {
        try {
          await Restart.restartApp(mode: RestartMode.process);
        } catch (_) {
          // 导入已提交，系统不支持重启时，保留下次启动的账号切换。
        }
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
      try {
        await Restart.restartApp(mode: RestartMode.process);
      } catch (_) {
        _showMessage('导入已完成，请手动重启应用以应用设置');
      }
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
