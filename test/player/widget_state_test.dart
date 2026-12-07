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
    final service = NotificationService()..initialize(BaseAudioHandler());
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
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
