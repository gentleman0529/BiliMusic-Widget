import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:bilimusic/app/app_providers.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/domain/playlist.dart';
import 'package:bilimusic/features/player/models/player_state.dart';
import 'package:bilimusic/features/player/playback_providers.dart';
import 'package:bilimusic/features/playlist/playlist_providers.dart';
import 'package:bilimusic/features/playlist/widgets/playlist_hero.dart';
import 'package:bilimusic/features/playlist/widgets/playlist_resume_row.dart';
import 'package:bilimusic/features/playlist/widgets/playlist_song_list.dart';
import 'package:bilimusic/shared/ui/tokens/bm_tokens.dart';
import 'package:bilimusic/shared/ui/overlay/bm_toast.dart';

void showPlaybackFailure(BuildContext context) {
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
  showBmToast(context, '暂时无法播放，请检查网络后重试', status: BmToastStatus.error);
}

/// 歌单页共享骨架：歌单头 + 曲目卡。
///
/// 横竖屏只差 Hero 方向与左右边距；横屏通栏，边距由壳层给。
class PlaylistContent extends ConsumerWidget {
  const PlaylistContent({
    super.key,
    required this.isLandscape,
    required this.songs,
    required this.isLiked,
    required this.onSongTap,
    required this.onToggleLike,
    required this.onPlayAll,
    required this.onTogglePlayMode,
    required this.onAddToPlaylist,
    required this.onExportEntries,
    required this.onImportEntries,
    required this.onOfflineCacheAll,
    this.playlistId,
    this.currentPlaylist,
    this.onRemoveSong,
    this.onRemoveMany,
    required this.onCacheMany,
    this.canImportEntries = true,
  });

  final bool isLandscape;
  final String? playlistId;
  final List<Music> songs;
  final Playlist? currentPlaylist;
  final bool isLiked;
  final Function(Music) onSongTap;
  final VoidCallback onToggleLike;
  final VoidCallback onPlayAll;
  final VoidCallback onTogglePlayMode;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onExportEntries;
  final VoidCallback onImportEntries;
  final VoidCallback onOfflineCacheAll;
  final Function(Music)? onRemoveSong;
  final Future<bool> Function(List<Music>)? onRemoveMany;

  /// 多选后批量缓存选中曲目：与歌单是否可编辑无关，任何曲目表都能用。
  final Future<void> Function(List<Music>) onCacheMany;
  final bool canImportEntries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final horizontal = isLandscape ? BmTokens.contentInset : BmTokens.pageInset;
    final playlist = currentPlaylist ?? _fallbackPlaylist();

    final bookmarks = ref.watch(playlistServiceProvider).bookmarks;
    final current = ref.watch(currentMusicProvider);
    final playing = ref.watch(
      playerStateProvider.select((state) => state is PlayerPlaying),
    );

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            isLandscape ? 0 : BmTokens.s3,
            horizontal,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: PlaylistHero(
              playlist: playlist,
              playMode: ref.watch(playModeProvider),
              songs: songs,
              isLandscape: isLandscape,
              isLiked: isLiked,
              onPlayAll: onPlayAll,
              onTogglePlayMode: onTogglePlayMode,
              onToggleLike: onToggleLike,
              onAddToPlaylist: onAddToPlaylist,
              onExportEntries: onExportEntries,
              onImportEntries: onImportEntries,
              onOfflineCacheAll: onOfflineCacheAll,
              canImportEntries: canImportEntries,
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: BmTokens.s4)),
        ListenableBuilder(
          listenable: bookmarks,
          builder: (context, _) {
            final mark = bookmarks.forPlaylist(playlistId);
            final index = mark?.findIn(songs) ?? -1;
            Future<void> resume() => ref
                .read(playerCoordinatorProvider)
                .playPlaylist(
                  songs,
                  playlistId: playlistId,
                  resumeFrom: mark,
                  onFailure: () => showPlaybackFailure(context),
                );

            return SliverMainAxisGroup(
              slivers: [
                if (mark != null && index >= 0)
                  SliverToBoxAdapter(
                    child: PlaylistResumeRow(
                      index: index,
                      title: songs[index].title,
                      position: mark.position,
                      isLandscape: isLandscape,
                      isPlaying:
                          playing &&
                          bookmarks.current?.playlistId == playlistId &&
                          current?.sameTrackAs(songs[index]) == true,
                      onResume: resume,
                    ),
                  ),
                // 曲目数据已在内存里给全，曲目表按滚动视口懒构建，不截断行数。
                PlaylistSongList(
                  playlistId: playlistId,
                  songs: songs,
                  currentPlayingMusic: playing ? current : null,
                  bookmarkIndex: index,
                  onResume: index >= 0 ? resume : null,
                  onSongTap: onSongTap,
                  usesCurrentQueue: () => ref
                      .read(playerCoordinatorProvider)
                      .usesPlaylist(
                        songs,
                        playlistId:
                            playlistId == 'queue' || playlistId == 'history'
                            ? null
                            : playlistId,
                      ),
                  isEditable: playlistId != null,
                  onRemove: playlistId != null ? onRemoveSong : null,
                  onRemoveMany: playlistId != null ? onRemoveMany : null,
                  onCacheMany: onCacheMany,
                  isLandscape: isLandscape,
                  horizontalInset: horizontal,
                ),
              ],
            );
          },
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: isLandscape ? 0 : BmTokens.s6),
        ),
        // 给竖屏浮动的迷你播放器 / Dock 让位；横屏该值即底部安全区。
        SliverToBoxAdapter(
          child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }

  /// 未拿到歌单详情时的兜底（搜索结果等临时列表）。
  Playlist _fallbackPlaylist() {
    final now = DateTime.now();
    return Playlist(id: 'temp', name: '播放列表', createdAt: now, updatedAt: now);
  }
}
