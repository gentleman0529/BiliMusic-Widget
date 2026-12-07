import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:bilimusic/app/app_providers.dart';
import 'package:bilimusic/features/player/logic/player_coordinator.dart';
import 'package:bilimusic/features/playlist/playlist_service.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/playlist.dart';
import 'package:bilimusic/domain/up_profile.dart';
import 'package:bilimusic/app/shells/shell_page_manager.dart';
import 'package:bilimusic/features/offline/offline_providers.dart';
import 'package:bilimusic/features/playlist/playlist_providers.dart';
import 'package:bilimusic/shared/ui/controls/bm_field.dart';
import 'package:bilimusic/shared/ui/overlay/bm_dialog.dart';
import 'package:bilimusic/shared/utils/share_helpers.dart';
import 'package:super_context_menu/super_context_menu.dart';

Future<void> openMusicDetail(
  BuildContext context,
  Music music,
  PlayerCoordinator player,
) async {
  try {
    if (!(player.currentMusic?.sameTrackAs(music) ?? false)) {
      await player.playMusic(music);
    }
    if (context.mounted && (player.currentMusic?.sameTrackAs(music) ?? false)) {
      ShellPageManager.instance.goToDetail();
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('打开详情失败: $error')));
    }
  }
}

/// Builds a context menu for the given music.
///
/// [ref] 可选：传了就多一个「下载到离线缓存」项（需要 Provider 访问权限）。
/// 不传时菜单与历史行为一致——调用方是 [State]（没有 ref）时不必为此改结构。
Menu buildMusicContextMenu({
  required BuildContext context,
  required Music music,
  required PlayerCoordinator playerCoordinator,
  required PlaylistCommands commands,
  PlaylistService? playlistService,
  VoidCallback? onRemoveFromPlaylist,
  WidgetRef? ref,
}) {
  final isFav = commands.isFavorite(music);

  return Menu(
    children: [
      MenuAction(
        title: '歌曲详情',
        image: MenuImage.icon(Icons.music_note_outlined),
        callback: () => openMusicDetail(context, music, playerCoordinator),
      ),
      MenuAction(
        title: '播放',
        image: MenuImage.icon(Icons.play_arrow),
        callback: () async {
          try {
            await playerCoordinator.playMusic(music);
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text('开始播放"${music.title}"')));
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('播放失败: $e')));
            }
          }
        },
      ),
      MenuAction(
        title: '下一首播放',
        image: MenuImage.icon(Icons.playlist_play),
        callback: () async {
          try {
            await playerCoordinator.playNextFromIndex(music);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已添加到下一首播放"${music.title}"')),
              );
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('添加下一首播放失败: $e')));
            }
          }
        },
      ),
      MenuAction(
        title: isFav ? '取消收藏' : '收藏',
        image: MenuImage.icon(isFav ? Icons.favorite : Icons.favorite_border),
        callback: () async {
          try {
            if (isFav) {
              await commands.removeFromFavorites(music);
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已取消收藏')));
              }
            } else {
              await commands.addToFavorites(music);
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已添加到收藏')));
              }
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('收藏操作失败: $e')));
            }
          }
        },
      ),
      MenuSeparator(),
      MenuAction(
        title: music.artist.name.trim().isEmpty
            ? '查看 UP 主'
            : music.artist.displayName,
        image: MenuImage.icon(Icons.person_outline),
        attributes: const MenuActionAttributes(),
        callback: () => _openArtist(context, music),
      ),
      if (playlistService != null) ...[
        MenuSeparator(),
        _buildAddToPlaylistSubmenu(context, music, playlistService),
      ],
      if (onRemoveFromPlaylist != null) ...[
        MenuSeparator(),
        MenuAction(
          title: '从歌单中移除',
          image: MenuImage.icon(Icons.playlist_remove),
          attributes: const MenuActionAttributes(destructive: true),
          callback: () => onRemoveFromPlaylist(),
        ),
      ],
      MenuSeparator(),
      if (ref != null)
        MenuAction(
          title: '离线缓存',
          image: MenuImage.icon(Icons.download_outlined),
          callback: () =>
              performOfflineDownload(ref: ref, music: music, context: context),
        ),
      MenuAction(
        title: '分享',
        image: MenuImage.icon(Icons.share),
        callback: () => shareMusic(music),
      ),
      if (music.id.isNotEmpty)
        MenuAction(
          title: '打开原网页',
          image: MenuImage.icon(Icons.open_in_new),
          callback: () => openOriginalPage(music),
        ),
    ],
  );
}

Menu _buildAddToPlaylistSubmenu(
  BuildContext context,
  Music music,
  PlaylistService playlistService,
) {
  List<Playlist> userPlaylists = [];
  try {
    userPlaylists = playlistService.userPlaylistsSnapshot;
  } catch (e) {
    debugPrint('Failed to load user playlists: $e');
  }

  return Menu(
    title: '添加到歌单',
    image: MenuImage.icon(Icons.playlist_add),
    children: [
      MenuAction(
        title: '新建歌单',
        image: MenuImage.icon(Icons.add),
        callback: () => _createNewPlaylist(context, playlistService),
      ),
      MenuSeparator(),
      MenuAction(
        title: '我的收藏',
        image: MenuImage.icon(Icons.favorite_outline),
        callback: () async {
          try {
            if (playlistService.isFavorite(music)) {
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('该歌曲已在"我的收藏"中')));
              }
            } else {
              await playlistService.addToFavorites(music);
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已添加到"我的收藏"')));
              }
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('添加失败: $e')));
            }
          }
        },
      ),
      if (userPlaylists.isNotEmpty) MenuSeparator(),
      ...userPlaylists.map(
        (playlist) => MenuAction(
          title: playlist.name,
          callback: () async {
            try {
              await playlistService.addSongToUserPlaylist(playlist.id, music);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已添加到歌单"${playlist.name}"')),
                );
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('添加失败: $e')));
              }
            }
          },
        ),
      ),
    ],
  );
}

/// 打开 UP 页。
///
/// 条目上的 mid 常年可能为空（本地旧数据、非稿件来源），所以这里先过一遍
/// [ApiService.ensureMid]：缺 mid 才拉一次详情补齐，成功再跳页。
Future<void> _openArtist(BuildContext context, Music music) async {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  Music detailed;
  try {
    detailed = await ProviderScope.containerOf(context)
        .read(apiServiceProvider)
        .ensureMid(music);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('获取 UP 主信息失败: $e')));
    return;
  }
  if (!detailed.artist.hasMid) {
    messenger.showSnackBar(const SnackBar(content: Text('该稿件没有 UP 主信息')));
    return;
  }
  ShellPageManager.instance.goToArtist(
    up: UpProfile(
      mid: detailed.artist.mid,
      name: detailed.artist.name,
      face: detailed.artist.face,
    ),
  );
}

Future<void> _createNewPlaylist(
  BuildContext context,
  PlaylistService playlistService,
) {
  return showBmDialog<void>(
    context: context,
    builder: (_) => _CreatePlaylistDialog(service: playlistService),
  );
}

/// 新建歌单输入面板：名称为空时就地提示；创建失败保留面板，可直接重试。
class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog({required this.service});

  final PlaylistService service;

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final TextEditingController _controller = TextEditingController();

  String? _errorText;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = '请输入歌单名称');
      return;
    }
    if (_busy) return;
    // 跨 async gap 前先拿到 navigator 与 messenger。
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      await widget.service.createPlaylist(name: name);
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text('已创建歌单"$name"')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('创建歌单失败: $e')));
    }
  }

  void _cancel() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    return BmDialog(
      title: '创建新歌单',
      hasFields: true,
      content: BmField(
        controller: _controller,
        label: '歌单名称',
        hintText: '请输入歌单名称',
        errorText: _errorText,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_errorText != null) setState(() => _errorText = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        BmDialogAction(label: '取消', enabled: !_busy, onPressed: _cancel),
        BmDialogAction(label: '创建', enabled: !_busy, onPressed: _submit),
      ],
    );
  }
}

/// 长按歌单列表项时弹出的上下文菜单。
/// 调用方应在用户歌单(非系统歌单)上调用;系统歌单无需包裹 ContextMenuWidget。
Menu buildPlaylistContextMenu({
  required BuildContext context,
  required Playlist playlist,
  required VoidCallback onRename,
  required VoidCallback onDelete,
}) {
  return Menu(
    children: [
      MenuAction(
        title: '重命名',
        image: MenuImage.icon(Icons.edit_outlined),
        callback: onRename,
      ),
      MenuSeparator(),
      MenuAction(
        title: '删除',
        image: MenuImage.icon(Icons.delete_outline),
        attributes: const MenuActionAttributes(destructive: true),
        callback: onDelete,
      ),
    ],
  );
}

/// 弹出输入框，确认后把歌单改名为用户输入的名称并提示 SnackBar。
/// 判定条件与删除一致：系统/默认歌单由调用方跳过，
/// [PlaylistService.renamePlaylist] 内部也会再拦一次。
Future<void> confirmAndRenamePlaylist({
  required BuildContext context,
  required Playlist playlist,
  required PlaylistCommands commands,
}) async {
  final newName = await showBmDialog<String>(
    context: context,
    builder: (dialogContext) =>
        _RenamePlaylistDialog(initialName: playlist.name),
  );

  if (newName == null || newName == playlist.name) return;
  if (!context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  try {
    await commands.renamePlaylist(playlist.id, newName);
    messenger.showSnackBar(SnackBar(content: Text('已将歌单重命名为"$newName"')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('重命名失败: $e')));
  }
}

/// 重命名输入面板：空名称时给出错误提示，不关闭对话框。
class _RenamePlaylistDialog extends StatefulWidget {
  const _RenamePlaylistDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenamePlaylistDialog> createState() => _RenamePlaylistDialogState();
}

class _RenamePlaylistDialogState extends State<_RenamePlaylistDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initialName.length,
        );

  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = '请输入歌单名称');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return BmDialog(
      title: '重命名歌单',
      hasFields: true,
      content: BmField(
        controller: _controller,
        label: '歌单名称',
        hintText: '请输入歌单名称',
        errorText: _errorText,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_errorText != null) setState(() => _errorText = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        BmDialogAction(
          label: '取消',
          onPressed: () => Navigator.of(context).pop(),
        ),
        BmDialogAction(label: '确定', onPressed: _submit),
      ],
    );
  }
}

/// 弹出确认对话框,确认后调用 [commands] 删除歌单并提示 SnackBar。
/// 三个调用点复用,避免重复实现 BmDialog 样板。
Future<void> confirmAndDeletePlaylist({
  required BuildContext context,
  required Playlist playlist,
  required PlaylistCommands commands,
}) async {
  final confirmed = await showBmDialog<bool>(
    context: context,
    builder: (dialogContext) => BmDialog(
      title: '确认删除',
      message: '确定要删除歌单"${playlist.name}"吗?此操作不可撤销',
      destructive: true,
      actions: [
        BmDialogAction(
          label: '取消',
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        BmDialogAction(
          label: '删除',
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  final name = playlist.name;
  await commands.deletePlaylist(playlist.id);
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已删除歌单"$name"')));
  }
}
