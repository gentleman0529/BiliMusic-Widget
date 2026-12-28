import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:bilimusic/domain/bili_image.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 通知管理服务
/// 职责：管理音频通知的更新和显示
///
/// 它同时是**我们上报给系统媒体会话的唯一出口**：`playbackState` / `mediaItem`
/// 进到这里，audio_service 再转给 Android 的 MediaSession。系统对媒体键
/// （耳机键）的方向判定用的就是这个状态，所以这里留了一份"最后上报值"给
/// 诊断测试页读。
class NotificationService {
  static const _widget = MethodChannel('local.gentleman.bilimusic/widget');
  BaseAudioHandler? _audioHandler;
  String _widgetMode = '列表循环';
  ({String title, String author, String art, bool playing, String mode})?
  _lastWidgetState;

  /// 最后一次上报给系统的媒体会话状态（null = 还没上报过）。
  PlaybackState? _lastPlaybackState;

  /// 最后一次上报的曲目。
  MediaItem? _lastMediaItem;

  /// 上报次数（含只改进度的那些，用于判断会话是否还在被喂）。
  int _playbackStatePushCount = 0;

  PlaybackState? get lastPlaybackState => _lastPlaybackState;
  MediaItem? get lastMediaItem => _lastMediaItem;
  int get playbackStatePushCount => _playbackStatePushCount;

  NotificationService();

  /// 初始化通知服务
  void initialize(BaseAudioHandler audioHandler) {
    _audioHandler = audioHandler;
    // 队列与系统媒体服务并行初始化，补发可能先到的恢复状态。
    final state = _lastPlaybackState;
    audioHandler.mediaItem.add(_lastMediaItem);
    if (state != null) audioHandler.playbackState.add(state);
    _updateWidget();
  }

  /// 更新媒体通知信息
  /// 注意：直接调用，不依赖UI线程回调，确保后台也能正常工作
  void updateMediaInfo(Music music) {
    final mediaItem = MediaItem(
      id: music.id,
      title: music.title,
      artist: music.artist.displayName,
      album: music.album,
      duration: music.duration ?? Duration.zero,
      artUri: Uri.parse(biliSquareUrl(music.coverUrl, 256)),
    );

    _lastMediaItem = mediaItem;
    _audioHandler?.mediaItem.add(mediaItem);
    _updateWidget();
  }

  /// 更新播放状态
  void updatePlaybackState({
    required bool playing,
    required Duration position,
    Duration? bufferedPosition,
    double speed = 1.0,
    AudioProcessingState processingState = AudioProcessingState.ready,
    List<MediaControl> controls = const [],
  }) {
    final state = PlaybackState(
      controls: controls,
      playing: playing,
      updatePosition: position,
      bufferedPosition: bufferedPosition ?? Duration.zero,
      speed: speed,
      processingState: processingState,
    );

    _lastPlaybackState = state;
    _playbackStatePushCount++;
    _audioHandler?.playbackState.add(state);
    _updateWidget();
  }

  /// 获取媒体控制按钮
  List<MediaControl> getMediaControls({
    required bool hasPlaylist,
    required int? currentIndex,
    required int playlistLength,
    required bool isPlaying,
    required bool isFavorite,
    required int widgetPlayMode,
  }) {
    _widgetMode = ['列表循环', '单曲循环', '随机播放'][widgetPlayMode];
    // 当播放列表为空时返回空列表
    if (!hasPlaylist) {
      return [];
    }

    // 当播放列表不为空但当前索引无效时返回基本控件
    if (currentIndex == null || currentIndex < 0) {
      return [MediaControl.play];
    }

    return [
      MediaControl.skipToPrevious,
      if (isPlaying) MediaControl.pause else MediaControl.play,
      MediaControl.skipToNext,
      MediaControl(
        androidIcon: const [
          'drawable/ic_widget_repeat',
          'drawable/ic_widget_repeat_one',
          'drawable/ic_widget_shuffle',
        ][widgetPlayMode],
        label: _widgetMode,
        action: MediaAction.custom,
        customAction: const CustomMediaAction(name: 'widget_toggle_play_mode'),
      ),
      MediaControl(
        androidIcon: isFavorite
            ? 'drawable/ic_favorite'
            : 'drawable/ic_favorite_border',
        label: isFavorite ? '取消收藏' : '收藏',
        action: MediaAction.custom,
        customAction: const CustomMediaAction(name: 'favorite'),
      ),
    ];
  }

  /// 发送自定义事件
  void sendCustomEvent(Map<String, dynamic> event) {
    _audioHandler?.customEvent.add(event);
  }

  /// 队列为空时，系统媒体会话和桌面组件都不再展示上一首。
  /// 仅仅按「停止」则保留曲目，用户仍可从原进度续播。
  void clearQueue() {
    if (_lastMediaItem != null) {
      _lastMediaItem = null;
      _audioHandler?.mediaItem.add(null);
    }
    stop();
  }

  /// 停止通知
  void stop() {
    final state = PlaybackState(
      controls: [],
      processingState: AudioProcessingState.idle,
      playing: false,
      updatePosition: Duration.zero,
    );
    _lastPlaybackState = state;
    _playbackStatePushCount++;
    _audioHandler?.playbackState.add(state);
    _updateWidget();
  }

  void _updateWidget() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final item = _lastMediaItem;
    final state = (
      title: item?.title ?? 'BiliMusic',
      author: item?.artist ?? '点此打开播放器',
      art: item?.artUri?.toString() ?? '',
      playing: _lastPlaybackState?.playing ?? false,
      mode: _widgetMode,
    );
    if (state == _lastWidgetState) return;
    _lastWidgetState = state;
    unawaited(
      _widget
          .invokeMethod<void>('update', {
            'title': state.title,
            'author': state.author,
            'art': state.art,
            'playing': state.playing,
            'mode': state.mode,
          })
          .catchError((Object error) {
            if (_lastWidgetState == state) _lastWidgetState = null;
          }),
    );
  }
}
