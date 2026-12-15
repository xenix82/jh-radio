import 'dart:async';
import 'dart:io' show Platform, exit;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:media_kit/media_kit.dart';

import 'channel.dart';
import 'favorites.dart' show lastChannelPref;
import 'hls_relay.dart';
import 'log.dart';
import 'resolver.dart';

/// Android 네이티브(MainActivity)의 Shazam/구글 노래 찾기. 연 앱 이름, 없으면 null.
const songChannel = MethodChannel('moonlight/song');

/// 슬립 타이머 남은 시간 문구: '25분 뒤 종료', '1시간 20분 뒤 종료'.
String sleepLeft(DateTime t, [DateTime? now]) {
  final m = ((t.difference(now ?? DateTime.now()).inSeconds) / 60).ceil().clamp(1, 100000);
  final text = m < 60 ? '$m분' : m % 60 == 0 ? '${m ~/ 60}시간' : '${m ~/ 60}시간 ${m % 60}분';
  return '$text 뒤 종료';
}

/// media_kit Player를 audio_service(Android 알림/백그라운드)에 연결.
/// Windows는 audio_service 미지원이라 AudioService.init 없이 이 객체만 직접 쓴다.
class RadioHandler extends BaseAudioHandler {
  final Player player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
  final relay = HlsRelay();
  Channel? current;
  String? error;

  RadioHandler() {
    sleepAt.addListener(refreshMediaItem); // 켜고 끌 때 알림/잠금 화면 문구도 바로
    player.stream.playing.listen((v) => log('player playing=$v'));
    player.stream.buffering.listen((v) => log('player buffering=$v'));
    player.stream.completed.listen((v) => log('player completed=$v'));
    player.stream.error.listen((e) => log('player error=$e'));
    player.stream.log.listen((l) => log('mpv ${l.level} ${l.prefix}: ${l.text.trim()}'));
    player.stream.playing.listen((_) => _publish());
    player.stream.buffering.listen((_) => _publish());
    player.stream.error.listen((e) {
      // 일시정지/정지 뒤의 오류는 우리가 끊어서 난 것이라 무시 (에러 문구는 _open 실패/재연결 포기 때만).
      // 재생 중이면 다시 연결. 채널을 바꾼 직후의 오류는 대개 이전 스트림이 끊긴 것이라 잠시 지켜본다.
      if (!_want) return;
      _justOpened ? _recheck('player error: $e') : _retry('player error: $e');
    });
    // 라이브는 끝나지 않는다: 끝났다면 중계가 끊긴 것 → 다시 연결.
    // 채널을 바꿀 때 이전 스트림의 '끝남'이 늦게 올 수 있어 열고 5초간은 무시 (중계는 25초 전엔 안 끊는다).
    player.stream.completed.listen((v) {
      if (v) _justOpened ? _recheck('completed') : _retry('completed');
    });
    // 소리가 실제로 나오기 시작하면 재연결 횟수를 처음부터 (두 이벤트 순서는 그때그때 다르다)
    void resetIfSounding() {
      if (player.state.playing && !player.state.buffering) _retries = 0;
    }
    player.stream.buffering.listen((_) => resetIfSounding());
    player.stream.playing.listen((_) => resetIfSounding());
    // 버퍼링이 40초 넘게 이어지면(에러/끝남 신호도 없이 멈춘 경우) 다시 연결
    Timer? stuck;
    player.stream.buffering.listen((b) {
      stuck?.cancel();
      if (!b || !_want) return;
      final g = _openGen;
      stuck = Timer(const Duration(seconds: 40), () {
        if (g == _openGen && _want && player.state.buffering) _retry('buffering 40s');
      });
    });
  }

  /// 열고 5초 안의 오류/끝남은 대개 이전 스트림 것: 10초 뒤에도 같은 열기인데 소리가 안 나오면 재연결.
  /// (버퍼링에 멈춘 경우도 포함. SBS처럼 첫 소리가 늦은 채널도 10초면 나온다.)
  void _recheck(String why) {
    final g = _openGen; // 일시정지/다른 채널/재연결이면 번호가 바뀌어 무시된다
    Timer(const Duration(seconds: 10), () {
      final sounding = player.state.playing && !player.state.buffering;
      if (g == _openGen && _want && !sounding) _retry(why);
    });
  }

  /// 사용자가 듣고 싶어 하는 상태 (재생 누름 ~ 일시정지/정지 누름). 이때만 재연결과 잠금.
  bool _want = false;
  int _retries = 0;
  DateTime _openedAt = DateTime(2000);
  int _openGen = 0; // 열기 요청 번호: 늦게 끝난 이전 요청이 재생을 덮어쓰지 않게
  Timer? _retryTimer;

  bool get _justOpened => DateTime.now().difference(_openedAt) < const Duration(seconds: 5);

  /// 끊기면 2, 5, 10, 30, 30...초 간격으로 다시 연결 (주소도 새로 받는다). 약 12분 실패하면 포기.
  void _retry(String why) {
    final c = current;
    if (!_want || c == null || _retryTimer != null) return;
    if (_retries >= 26) { // 2+5+10+30×23 ≈ 12분
      log('reconnect give up: $why');
      _setWant(false);
      error = '연결이 계속 끊깁니다';
      player.stop();
      relay.stop();
      _publish();
      return;
    }
    final wait = const [2, 5, 10, 30][_retries.clamp(0, 3)];
    _retries++;
    log('reconnect #$_retries in ${wait}s: $why');
    _retryTimer = Timer(Duration(seconds: wait), () {
      _retryTimer = null;
      if (_want && current == c) _open(c);
    });
  }

  /// 화면이 꺼져도 CPU/Wi-Fi가 잠들지 않게 (Android, 재생 중에만).
  void _setWant(bool v) {
    if (!v) {
      _openGen++; // 진행 중인 열기 취소
      _retryTimer?.cancel();
      _retryTimer = null;
    }
    if (_want == v) return;
    _want = v;
    if (Platform.isAndroid) {
      songChannel.invokeMethod('lock', v).catchError((Object e) => log('lock 실패: $e'));
    }
  }

  AudioProcessingState? _lastState;

  void _publish() {
    // 듣는 중(_want)엔 채널을 바꾸는 사이 플레이어가 잠깐 playing=false여도 "재생 중"으로 알린다:
    // 아니면 audio_service가 백그라운드 재생 서비스를 내려, 화면 꺼진 채 앱 네트워크가 막힐 수 있다.
    final playing = _want || player.state.playing;
    final state = error != null
        ? AudioProcessingState.error
        : current == null
            ? AudioProcessingState.idle
            : player.state.buffering
                ? AudioProcessingState.buffering
                : AudioProcessingState.ready;
    if (state != _lastState) log('state $state playing=$playing want=$_want');
    _lastState = state;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        // 정지 대신 ✕: 눌러서 재생을 끝내고 앱까지 종료 (customAction 'quit')
        MediaControl.custom(androidIcon: 'drawable/ic_quit', label: '종료', name: 'quit'),
      ],
      androidCompactActionIndices: const [0, 1, 2],
      processingState: state,
      playing: playing,
    ));
  }

  /// 앞/뒤 넘기기 대상: 전체 채널 (화면 목록 순서). UI가 바뀔 때마다 넣어준다.
  List<Channel> channels = [];

  /// 화면 없이 시작해도(Android Auto) 채널이 있게 main이 채우는 작업.
  Future<void> ready = Future.value();

  /// Android Auto의 채널 목록.
  // ponytail: 즐겨찾기/순서를 바꾸면 차 화면은 다시 연결할 때 반영. 바로 반영하려면 subscribeToChildren.
  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) async {
    if (parentMediaId != AudioService.browsableRootId) return const [];
    await ready;
    return [for (final c in channels) MediaItem(id: c.id, title: c.name, playable: true)];
  }

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    await ready;
    final c = channels.where((c) => c.id == mediaId).firstOrNull;
    log('car play $mediaId');
    if (c != null) await playChannel(c);
  }

  @override
  Future<void> skipToNext() => _skip(1);

  @override
  Future<void> skipToPrevious() => _skip(-1);

  Future<void> _skip(int d) async {
    final c = neighbor(channels, current, d);
    log('skip $d → ${c?.id}');
    if (c == null) return;
    await playChannel(c);
    _announce(c);
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'quit') await quit();
  }

  /// 재생을 끝내고(알림 포함) 앱을 완전히 종료한다.
  Future<void> quit() async {
    await stop();
    await Future<void>.delayed(const Duration(milliseconds: 300)); // 서비스/알림 정리 여유
    exit(0);
  }

  /// 이어폰/블루투스가 끊기면 앱을 끝낼지 (설정).
  bool exitOnUnplug = true;

  /// 이어폰/헤드폰이 빠지거나 블루투스가 끊겨 소리가 스피커로 넘어가려 할 때:
  /// 듣는 중이었다면 앱을 종료한다.
  Future<void> onBecomingNoisy() async {
    if (!_want || !exitOnUnplug) return;
    log('becoming noisy → quit');
    await quit();
  }

  /// 슬립 타이머: 정해 둔 시간이 되면 재생을 멈추고 앱 종료. null이면 꺼짐.
  final sleepAt = ValueNotifier<DateTime?>(null);
  Timer? _sleep;

  void setSleep(Duration? d) => setSleepAt(d == null ? null : DateTime.now().add(d));

  /// 정해 둔 시각에 끝낸다 (null이면 끔).
  void setSleepAt(DateTime? t) {
    _sleep?.cancel();
    sleepAt.value = t;
    if (t == null) return;
    _sleep = Timer(t.difference(DateTime.now()), () async {
      sleepAt.value = null;
      if (!_want) return; // 이미 멈췄으면 앱을 끌 이유가 없다
      log('sleep timer → quit');
      await quit();
    });
  }

  /// 음성 안내를 쓸지 (설정).
  bool announce = true;
  int _annId = 0;

  /// 화면(LCD)이 꺼진 채 넘기면 채널명/프로그램명을 읽어 준다 (Android). 켜져 있으면 글자로 보이니 읽지 않는다.
  /// 읽는 동안 라디오 소리는 낮춘다. 빠르게 여러 번 넘기면 마지막 것만.
  Future<void> _announce(Channel c) async {
    if (!announce || !Platform.isAndroid) return;
    final id = ++_annId;
    try {
      if (await songChannel.invokeMethod<bool>('interactive') != false) return; // 켜져 있거나 모름
      var title = c.name;
      try {
        title = (await describe?.call(c).timeout(const Duration(seconds: 2)))?.title ?? c.name;
      } catch (_) {} // 편성표를 못 받으면 채널명만
      if (id != _annId || current != c) return;
      await player.setVolume(25);
      final ok = await songChannel
          .invokeMethod<bool>('speak', announceText(c.name, title))
          .timeout(const Duration(seconds: 12), onTimeout: () => false);
      if (ok != true) log('announce 끝까지 못 읽음 (다른 안내로 끊김 또는 음성 엔진 문제)');
    } catch (e) {
      log('announce 실패: $e');
    } finally {
      if (id == _annId) await player.setVolume(100); // 더 새 안내가 있으면 그쪽이 복구
    }
  }

  /// 알림/잠금 화면에 보일 정보(프로그램명, 다음 프로그램, 이미지). main이 편성표로 채운다.
  Future<MediaItem> Function(Channel c)? describe;

  Future<void> refreshMediaItem() async {
    final c = current;
    if (c == null || describe == null) return;
    try {
      var m = await describe!(c);
      final t = sleepAt.value; // 알림/잠금 화면에도 남은 시간
      if (t != null) m = m.copyWith(artist: [?m.artist, sleepLeft(t)].join(' · '));
      if (current == c) mediaItem.add(m);
    } catch (e) {
      log('mediaItem 갱신 실패: $e');
    }
  }

  /// 마지막으로 재생한 채널 id (main이 저장된 값을 채운다).
  String? lastId;

  Future<void> playChannel(Channel c) async {
    lastId = c.id;
    lastChannelPref.save(c.id).catchError((Object e) => log('last_channel 저장 실패: $e'));
    _retries = 0;
    _setWant(false); // 진행 중인 재연결 취소
    _setWant(true);
    await _open(c);
  }

  Future<void> _open(Channel c) async {
    final gen = ++_openGen;
    bool stale() => gen != _openGen || !_want;
    log('play ${c.id}');
    _openedAt = DateTime.now();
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
      final url = await resolveStreamUrl(c);
      if (stale()) return; // 그사이 일시정지/정지/다른 채널
      final local = await relay.start(url);
      if (stale()) {
        if (!_want) await relay.stop();
        return;
      }
      _openedAt = DateTime.now(); // 이전 중계가 여기서 끊긴다
      await player.open(Media(local));
      if (!_want) await player.stop(); // 여는 사이 일시정지/정지 (다른 채널이면 _want는 true)
    } catch (e) {
      if (stale()) return;
      // 주소/중계부터 실패: 조용히 기다리게 하지 않고 바로 알린다 (재시도는 계속, 성공하면 지워진다)
      error = '연결 실패 · 다시 시도 중';
      _publish();
      _retry('open: $e');
    }
  }

  /// 예약 재생: 시스템 미디어 볼륨을 맞추고 0에서 서서히 키운다(약 20초).
  /// 20초 안에 소리가 안 나오면 기기 알람음으로 대신 깨운다 (소리가 나오기 시작하면 끈다).
  /// 60분 뒤에는 슬립 타이머로 끝낸다.
  Future<void> playReserved(Channel c, int volume) async {
    log('reserve play ${c.id} vol=$volume');
    await songChannel.invokeMethod('volume', volume);
    await player.setVolume(0);
    await playChannel(c);
    setSleep(const Duration(minutes: 60));
    var t = 0, fade = 0, ring = false;
    try {
      while (_want && current == c && fade < 20) {
        await Future<void>.delayed(const Duration(seconds: 1));
        t++;
        final sounding = player.state.playing && !player.state.buffering;
        if (sounding) {
          if (ring) await songChannel.invokeMethod('ringtone', ring = false);
          await player.setVolume((++fade * 5).toDouble());
        } else if (t >= 20 && !ring) {
          log('reserve: 20초 안에 소리 없음 → 알람음');
          await songChannel.invokeMethod('ringtone', ring = true);
        }
      }
    } finally {
      await player.setVolume(100); // 끊겼어도 다음에 0으로 남지 않게
    }
  }

  void _stopRingtone() {
    if (Platform.isAndroid) songChannel.invokeMethod('ringtone', false).catchError((Object e) => log('ringtone: $e'));
  }

  @override
  /// 라이브라 일시정지 뒤 이어 듣기는 의미가 없다: 스트림을 새로 열어 지금 방송으로 바로 간다.
  Future<void> play() async {
    await ready;
    // 고른 채널이 없으면(앱을 막 켠 상태, 차에서 처음 '재생') 마지막에 들은 채널, 그것도 없으면 첫 채널
    final c = current ?? channels.where((c) => c.id == lastId).firstOrNull ?? channels.firstOrNull;
    if (c != null) await playChannel(c);
  }

  /// 라이브는 이어 듣지 않으니(play가 새로 연다) 일시정지 = 중계/네트워크까지 멈춤.
  @override
  Future<void> pause() async {
    _stopRingtone();
    _setWant(false);
    await player.stop();
    await relay.stop();
    _publish();
  }

  @override
  Future<void> stop() async {
    _stopRingtone();
    _setWant(false);
    current = null;
    error = null;
    await player.stop();
    await relay.stop();
    _publish();
    await super.stop();
  }
}

/// 읽을 문장: "KBS 쿨FM. 폴킴의 가요광장" (DJ는 읽지 않는다). 프로그램 정보가 없으면 채널명만.
String announceText(String channel, String title) =>
    title == channel ? channel : '$channel. $title';

/// 목록에서 current의 앞(-1)/뒤(+1), 끝에서는 반대쪽으로 돈다.
/// current가 목록에 없으면 뒤=첫 번째, 앞=마지막. 빈 목록이면 null.
Channel? neighbor(List<Channel> list, Channel? current, int d) {
  if (list.isEmpty) return null;
  final i = list.indexWhere((c) => c.id == current?.id);
  if (i < 0) return d > 0 ? list.first : list.last;
  return list[(i + d) % list.length];
}
