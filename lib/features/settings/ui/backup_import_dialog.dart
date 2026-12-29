import 'package:flutter/material.dart';

import 'package:bilimusic/shared/ui/overlay/bm_dialog.dart';
import 'package:bilimusic/shared/ui/tokens/bm_colors.dart';
import 'package:bilimusic/shared/ui/tokens/bm_typography.dart';

import '../logic/data_migration_helper.dart';

typedef ImportChoice = ({bool merge, bool importCredentials});

/// 预览和最终写入共用已经校验过的备份，文件被替换也不会改变导入内容。
class BackupImportDialog extends StatefulWidget {
  const BackupImportDialog({super.key, required this.backup});

  final PickedBackup backup;

  @override
  State<BackupImportDialog> createState() => _BackupImportDialogState();
}

class _BackupImportDialogState extends State<BackupImportDialog> {
  late final _preview = widget.backup.preview;
  bool _merge = true;
  bool _login = false;

  @override
  Widget build(BuildContext context) {
    final backup = widget.backup;
    final colors = context.bmColors;
    final type = context.bmType;
    final lists = _preview.library;
    final time = _preview.exportedAt?.toLocal();
    final date = time == null
        ? '备份时间未知'
        : '备份于 ${time.toString().substring(0, 16)}';
    final counts = [
      if (lists.hasPlaylistIndex || lists.playlists.isNotEmpty)
        '歌单 ${lists.playlists.values.where((p) => !p.isDefault).length} 个',
      if (lists.favorites != null) '收藏 ${lists.favorites!.length} 首',
      if (lists.history != null) '历史 ${lists.history!.length} 首',
      if (lists.queue != null) '队列 ${lists.queue!.length} 首',
    ];
    return BmDialog(
      title: '导入预览',
      destructive: !_merge || _login,
      hasFields: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            date,
            style: type.caption.copyWith(color: colors.textSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceSunken,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  for (var i = 0; i < counts.length; i += 2)
                    Row(
                      children: [
                        for (final item in counts.skip(i).take(2))
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(
                                item,
                                textAlign: TextAlign.center,
                                style: type.label.copyWith(
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (lists.canReplace && !backup.compatibility.newerThanApp)
            SegmentedButton<bool>(
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: colors.accentSoft,
                selectedForegroundColor: colors.accentDeep,
                foregroundColor: colors.textSecondary,
              ),
              segments: const [
                ButtonSegment(value: true, label: Text('合并')),
                ButtonSegment(value: false, label: Text('覆盖')),
              ],
              selected: {_merge},
              onSelectionChanged: (v) => setState(() {
                _merge = v.single;
                if (_merge) _login = false;
              }),
            )
          else
            Text(
              backup.compatibility.newerThanApp
                  ? '备份来自更高版本，只允许合并。'
                  : '这份旧备份缺少部分列表，只允许合并。',
            ),
          const SizedBox(height: 12),
          Text(
            _merge
                ? '补充歌单、收藏、历史和标签，重复歌曲只保留一份。保留本机设置、账号和播放队列。'
                : '用备份中的列表和设置替换本机数据，播放将暂停。空列表也会覆盖原内容。',
            style: type.label.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: 8),
          if (!_merge && backup.data.containsKey('cookies'))
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _login,
              title: Text(!_preview.signedIn ? '同时退出本机账号' : '同时替换本机登录信息'),
              subtitle: Text(
                !_preview.signedIn
                    ? '备份为未登录状态，勾选后清除本机登录信息并重启。'
                    : '勾选后会重启应用，切换账号和同步记录。请只使用可信备份。',
              ),
              onChanged: (v) => setState(() => _login = v ?? false),
            )
          else if (!_merge)
            const Text('此备份未包含账号信息，将保留本机登录状态。'),
          const SizedBox(height: 8),
          Text(
            '写入前会暂存原数据，失败时自动还原。',
            textAlign: TextAlign.center,
            style: type.caption.copyWith(color: colors.textSecondary),
          ),
        ],
      ),
      actions: [
        BmDialogAction(label: '取消', onPressed: () => Navigator.pop(context)),
        BmDialogAction(
          label: _merge ? '确认合并' : '确认覆盖',
          onPressed: () => Navigator.pop<ImportChoice>(context, (
            merge: _merge,
            importCredentials: _login,
          )),
        ),
      ],
    );
  }
}
