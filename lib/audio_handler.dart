import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:media_kit/media_kit.dart';

import 'channel.dart';
import 'hls_relay.dart';
import 'log.dart';
import 'resolver.dart';

/// Android 네이티브(MainActivity)의 Shazam/구글 노래 찾기. 연 앱 이름, 없으면 null.
const songChannel = MethodChannel('local.radio.app/song');

/// media_kit Player를 audio_service(Android 알림/백그라운드)에 연결.
/// Windows는 audio_service 미지원이라 AudioService.init 없이 이 객체만 직접 쓴다.
class RadioHandler extends BaseAudioHandler {
  final Player player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
  final relay = HlsRelay();
  Channel? current;
  String? error;

  RadioHandler() {
    player.stream.playing.listen((v) => log('player playing=$v'));
    player.stream.buffering.listen((v) => log('player buffering=$v'));
    player.stream.completed.listen((v) => log('player completed=$v'));
    player.stream.error.listen((e) => log('player error=$e'));
    player.stream.log.listen((l) => log('mpv ${l.level} ${l.prefix}: ${l.text.trim()}'));
    player.stream.playing.listen((_) => _publish());
    player.stream.buffering.listen((_) => _publish());
    player.stream.error.listen((e) {
      error = e;
      _publish();
    });
  }

  void _publish() {
    final playing = player.state.playing;
    final state = error != null
        ? AudioProcessingState.error
        : current == null
            ? AudioProcessingState.idle
            : player.state.buffering
                ? AudioProcessingState.buffering
                : AudioProcessingState.ready;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      androidCompactActionIndices: const [0, 1, 2],
      processingState: state,
      playing: playing,
    ));
  }

  /// 앞/뒤 넘기기 대상: 즐겨찾기 채널 (화면에서 정한 순서). UI가 바뀔 때마다 넣어준다.
  List<Channel> favorites = [];

  @override
  Future<void> skipToNext() => _skip(1);

  @override
  Future<void> skipToPrevious() => _skip(-1);

  Future<void> _skip(int d) async {
    final c = neighbor(favorites, current, d);
    if (c != null) await playChannel(c);
  }

  /// 알림/잠금 화면에 보일 정보(프로그램명, 다음 프로그램, 이미지). main이 편성표로 채운다.
  Future<MediaItem> Function(Channel c)? describe;

  Future<void> refreshMediaItem() async {
    final c = current;
    if (c == null || describe == null) return;
    try {
      final m = await describe!(c);
      if (current == c) mediaItem.add(m);
    } catch (e) {
      log('mediaItem 갱신 실패: $e');
    }
  }

  Future<void> playChannel(Channel c) async {
    log('play ${c.id}');
    current = c;
    error = null;
    mediaItem.add(MediaItem(id: c.id, title: c.name));
    _publish();
    refreshMediaItem();
    try {
      // media_kit 기본 network-timeout=5초. SBS는 세그먼트가 ~10초 간격이라
      // 중계 데이터 공백이 5초를 넘으면 mpv가 스트림 끝으로 판단하고 멈춘다.
      await (player.platform as NativePlayer)
          .setProperty('network-timeout', '30');
      final local = await relay.start(await resolveStreamUrl(c));
      await player.open(Media(local));
    } catch (e) {
      if (current == c) {
        error = e.toString();
        _publish();
      }
    }
  }

  @override
  /// 라이브라 일시정지 뒤 이어 듣기는 의미가 없다: 스트림을 새로 열어 지금 방송으로 바로 간다.
  Future<void> play() async {
    final c = current;
    if (c != null) await playChannel(c);
  }

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    current = null;
    error = null;
    await player.stop();
    await relay.stop();
    _publish();
    await super.stop();
  }
}

/// 목록에서 current의 앞(-1)/뒤(+1), 끝에서는 반대쪽으로 돈다.
/// current가 목록에 없으면 뒤=첫 번째, 앞=마지막. 빈 목록이면 null.
Channel? neighbor(List<Channel> list, Channel? current, int d) {
  if (list.isEmpty) return null;
  final i = list.indexWhere((c) => c.id == current?.id);
  if (i < 0) return d > 0 ? list.first : list.last;
  return list[(i + d) % list.length];
}
