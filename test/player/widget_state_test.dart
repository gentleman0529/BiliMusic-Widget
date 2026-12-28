import 'package:audio_service/audio_service.dart';
import 'package:bilimusic/domain/artist.dart';
import 'package:bilimusic/domain/music.dart';
import 'package:bilimusic/features/player/logic/notification_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('桌面唱片组件收到歌曲、播放状态和模式，播放进度不触发重复刷新', (tester) async {
    const channel = MethodChannel('local.gentleman.bilimusic/widget');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    final handler = BaseAudioHandler();
    final service = NotificationService()..initialize(handler);
    service.updateMediaInfo(
      Music(
        id: 'test',
        title: '歌曲',
        artist: const Artist(name: '歌手'),
        album: '',
        coverUrl: 'https://i0.hdslb.com/cover.png',
        audioUrl: '',
      ),
    );
    final controls = service.getMediaControls(
      hasPlaylist: true,
      currentIndex: 0,
      playlistLength: 2,
      isPlaying: true,
      isFavorite: false,
      widgetPlayMode: 2,
    );
    service.updatePlaybackState(
      playing: true,
      position: Duration.zero,
      controls: controls,
    );
    service.updatePlaybackState(
      playing: true,
      position: const Duration(seconds: 2),
      controls: controls,
    );
    await tester.pump();
    expect(calls.map((call) => call.method), ['update', 'update', 'update']);
    expect(calls.last.arguments, containsPair('title', '歌曲'));
    expect(calls.last.arguments, containsPair('author', '歌手'));
    expect(calls.last.arguments, containsPair('mode', '随机播放'));
    expect(calls.last.arguments, containsPair('playing', true));
    service.stop();
    await tester.pump();
    expect(calls.last.arguments, containsPair('playing', false));
    expect(calls.last.arguments, containsPair('title', '歌曲'));
    expect(handler.mediaItem.value?.id, 'test');

    service.clearQueue();
    await tester.pump();
    expect(handler.mediaItem.value, isNull);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(handler.playbackState.value.controls, isEmpty);
    expect(calls.last.arguments, {
      'title': 'BiliMusic',
      'author': '点此打开播放器',
      'art': '',
      'playing': false,
      'mode': '随机播放',
    });
    final count = calls.length;
    service.clearQueue();
    await tester.pump();
    expect(calls, hasLength(count));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  test('通知栏的三种播放模式使用对应图标，不与收藏图标混淆', () {
    final service = NotificationService();
    const icons = [
      'ic_widget_repeat',
      'ic_widget_repeat_one',
      'ic_widget_shuffle',
    ];
    for (var i = 0; i < icons.length; i++) {
      for (final favorite in [false, true]) {
        final controls = service.getMediaControls(
          hasPlaylist: true,
          currentIndex: 0,
          playlistLength: 1,
          isPlaying: true,
          isFavorite: favorite,
          widgetPlayMode: i,
        );
        final mode = controls.singleWhere(
          (control) => control.customAction?.name == 'widget_toggle_play_mode',
        );
        final heart = controls.singleWhere(
          (control) => control.customAction?.name == 'favorite',
        );
        expect(mode.androidIcon, 'drawable/${icons[i]}');
        expect(
          heart.androidIcon,
          favorite ? 'drawable/ic_favorite' : 'drawable/ic_favorite_border',
        );
        expect(mode.androidIcon, isNot(heart.androidIcon));
      }
    }
  });
}
