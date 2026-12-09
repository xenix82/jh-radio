// ignore_for_file: experimental_member_use  (audio_session의 AudioDeviceType)
import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'audio_handler.dart';
import 'channel.dart';
import 'favorites.dart';
import 'log.dart';
import 'schedule.dart';
import 'update.dart';

late final RadioHandler handler;

/// 1분마다 바뀌는 시계. 현재 프로그램/진행 막대가 이걸 듣고 다시 그린다.
final clock = ValueNotifier(DateTime.now());

const _bg = Color(0xFF08111F); // 남색 바탕
// 남색에 맞춘 푸른 회색 글자/선 (흰색 투명도 대신)
const _text2 = Color(0xFFB4C6E0);
const _text3 = Color(0xFF94A8C6);
const _text4 = Color(0xFF7C90AE);
const _text5 = Color(0xFF5B6E8C);
const _track = Color(0xFF1E2F4C);
const _accent = Color(0xFFFF0033); // 유튜브 레드
const _onAirRed = Color(0xFFFF0033); // ON AIR 뱃지는 키 컬러와 상관없이 빨강

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  handler = Platform.isAndroid
      ? await AudioService.init(
          builder: RadioHandler.new,
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'local.radio.app.playback',
            androidNotificationChannelName: '라디오 재생',
            androidNotificationIcon: 'drawable/ic_stat_radio', // 단색이어야 상태표시줄에 보인다
          ),
        )
      : RadioHandler(); // ponytail: Windows는 audio_service 미지원, 미디어 키/트레이는 추후
  Timer.periodic(const Duration(minutes: 1), (_) => clock.value = DateTime.now());
  handler.describe = describeChannel;
  clock.addListener(handler.refreshMediaItem); // 프로그램이 바뀌면 알림도 바뀐다
  // 이어폰/헤드폰 연결이 끊기면(유선 뽑힘, 블루투스 끊김) 소리가 스피커로 새지 않게 재생을 끝내고 앱 종료
  if (Platform.isAndroid) {
    AudioSession.instance.then((s) {
      s.becomingNoisyEventStream.listen((_) => handler.onBecomingNoisy()); // 유선 등
      // 블루투스는 위 신호가 안 오는 기기가 있어(실측) 연결된 출력 기기가 사라지는 것을 직접 본다.
      // 통화용(SCO)은 통화가 끝날 때 사라지므로 제외.
      s.devicesChangedEventStream.listen((e) {
        const gone = {
          AudioDeviceType.bluetoothA2dp,
          AudioDeviceType.wiredHeadset,
          AudioDeviceType.wiredHeadphones,
          AudioDeviceType.usbAudio,
        };
        final d = e.devicesRemoved.where((d) => d.isOutput && gone.contains(d.type));
        if (d.isNotEmpty) {
          log('output removed: ${d.map((d) => d.type.name).join(',')}');
          handler.onBecomingNoisy();
        }
      });
    });
  }
  AppLifecycleListener(onStateChange: (s) => log('app $s')); // 화면 꺼짐/앱 전환 추정용
  runApp(MaterialApp(
    title: 'JH 라디오',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      // Windows 기본(Segoe UI)은 한글이 없어 섞여 보인다 → 맑은 고딕. Android는 시스템 기본.
      fontFamily: Platform.isWindows ? 'Malgun Gothic' : null,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: _bg,
      colorScheme: ColorScheme.fromSeed(
          seedColor: _accent, brightness: Brightness.dark, surface: _bg),
      appBarTheme: const AppBarTheme(backgroundColor: _bg, scrolledUnderElevation: 0),
    ),
    home: const ChannelListPage(),
  ));
}

// ---------- 편성표 캐시: 30분(정각/30분)마다 새로 받는다. HTML 통째로 받는 CBS/TBS/BBS는 3시간 ----------

final _sched = <String, (String, Future<List<Program>>)>{};
final _lastGood = <String, List<Program>>{};
final _failedAt = <String, DateTime>{};

Future<List<Program>> scheduleOf(Channel c) {
  final n = DateTime.now();
  final every = const {'cbs', 'tbs', 'bbs'}.contains(_station(c)) ? 180 : 30;
  final slot = '${n.year}${n.month}${n.day}-${(n.hour * 60 + n.minute) ~/ every}';
  final hit = _sched[c.id];
  final failed = _failedAt[c.id];
  final retryNow = failed != null && n.difference(failed) > const Duration(minutes: 2);
  if (hit != null && hit.$1 == slot && !retryNow) return hit.$2;
  _failedAt.remove(c.id); // 재시도는 한 번만: 받는 동안 다시 부르면 위의 캐시를 돌려준다
  // 실패하면 마지막으로 받은 편성표를 계속 쓰고, 2분 뒤 다시 받는다.
  final f = fetchSchedule(c, n).then((l) {
    _failedAt.remove(c.id);
    return _lastGood[c.id] = l;
  }, onError: (_) {
    _failedAt[c.id] = DateTime.now();
    return _lastGood[c.id] ?? <Program>[];
  });
  _sched[c.id] = (slot, f);
  return f;
}

/// '제목 · DJ 이름 · 19:00–21:00'
String _progLine(Program p) => [
      p.title.trim(),
      if (p.host.isNotEmpty) 'DJ ${p.host}',
      '${_hm(p.start)}–${_hm(p.end)}',
    ].join(' · ');

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

double _progress(Program p, DateTime now) =>
    (now.difference(p.start).inSeconds / p.end.difference(p.start).inSeconds)
        .clamp(0.0, 1.0);

/// 현재 프로그램을 받아 그리는 위젯. 1분마다, 편성표가 새로 오면 다시 그린다.
class NowProgram extends StatelessWidget {
  final Channel channel;
  final Widget Function(BuildContext, Program? now, Program? next) builder;
  const NowProgram({super.key, required this.channel, required this.builder});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: clock,
        builder: (context, now, _) => FutureBuilder<List<Program>>(
          future: scheduleOf(channel),
          builder: (context, snap) => builder(context,
              currentProgram(snap.data ?? const [], now), nextProgram(snap.data ?? const [], now)),
        ),
      );
}

// ---------- 방송국 아트 타일 (로고 대신 색 + 글자) ----------

const _stationColors = {
  'kbs': [Color(0xFF1D4ED8), Color(0xFF60A5FA)],
  'mbc': [Color(0xFFBE123C), Color(0xFFFB7185)],
  'sbs': [Color(0xFFC2410C), Color(0xFFFBBF24)],
  'cbs': [Color(0xFF6D28D9), Color(0xFFC084FC)],
  'tbs': [Color(0xFF047857), Color(0xFF34D399)],
  'bbs': [Color(0xFFA16207), Color(0xFFFDE047)],
};

String _station(Channel c) => c.id.split('-').first;

/// 방송국 공식 로고. 못 찾은 곳(SBS, TBS, BBS)은 색 타일.
const _logos = {
  'kbs': 'https://res.static.kbs.co.kr/favorite.png',
  'mbc': 'https://www.google.com/s2/favicons?domain=imbc.com&sz=256',
  'cbs': 'https://www.cbs.co.kr/data/cbs/upload/save/company/cbs16901960123237.png',
};

/// 알림/잠금 화면: 제목=현재 프로그램, 다음 줄=채널명, 그림=프로그램 이미지 또는 로고.
/// (DJ와 다음 프로그램은 앱 화면에서만. 음성 안내도 이 제목과 채널명만 읽는다.)
Future<MediaItem> describeChannel(Channel c) async {
  final l = await scheduleOf(c);
  final p = currentProgram(l, DateTime.now());
  final art = p?.image ?? _logos[_station(c)];
  return MediaItem(
    id: c.id,
    title: p == null ? c.name : p.title.trim(),
    artist: p == null ? null : c.name,
    album: c.name,
    artUri: art == null ? null : Uri.parse(art),
  );
}

List<Color> _colorsOf(Channel c) =>
    _stationColors[_station(c)] ?? const [Colors.grey, Colors.blueGrey];

class StationArt extends StatelessWidget {
  final Channel channel;
  final double size;
  const StationArt({super.key, required this.channel, required this.size});

  @override
  Widget build(BuildContext context) => NowProgram(
        channel: channel,
        builder: (context, p, _) {
          final url = p?.image ?? _logos[_station(channel)];
          return ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.08),
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(fit: StackFit.expand, children: [
                url == null
                    ? _colorTile()
                    : Container(
                        color: Colors.white, // 로고는 흰 바탕에
                        padding: p?.image == null ? EdgeInsets.all(size * 0.12) : null,
                        child: Image.network(url,
                            fit: p?.image == null ? BoxFit.contain : BoxFit.cover,
                            errorBuilder: (_, _, _) => _colorTile()),
                      ),
              ]),
            ),
          );
        },
      );

  Widget _colorTile() {
    final sub = channel.name.split(' ').skip(1).join(' ').split(' (').first;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.08),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            gradient: LinearGradient(
                colors: _colorsOf(channel),
                begin: Alignment.topLeft,
                end: Alignment.bottomRight)),
        child: Stack(alignment: Alignment.center, children: [
          Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(_station(channel).toUpperCase(),
                style: TextStyle(
                    fontSize: size * 0.24, fontWeight: FontWeight.w900, color: Colors.white)),
            Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: size * 0.13, color: _text2)),
          ]),
        ]),
      ),
    );
  }
}

// ---------- 채널 목록 ----------

class ChannelListPage extends StatefulWidget {
  const ChannelListPage({super.key});
  @override
  State<ChannelListPage> createState() => _ChannelListPageState();
}

class _ChannelListPageState extends State<ChannelListPage> {
  final _fav = Favorites();
  final _recent = RecentPlays();
  List<Channel> _base = []; // channels.json 순서
  List<Channel> _all = []; // 화면 순서: 즐겨찾기 먼저, 각 그룹은 최근 재생 순
  Set<String> _favs = {};
  List<String> _played = [];

  @override
  void initState() {
    super.initState();
    () async {
      _base = await loadChannels();
      _favs = await _fav.load();
      _played = await _recent.load();
      handler.announce = await _announce.load();
      _resort();
    }();
    _offerUpdate();
  }

  /// 실행할 때 한 번: GitHub에 새 버전이 있으면 목록 위에 한 줄 (이 화면에만).
  (String, String)? _update; // (버전, 받을 주소)
  Future<void> _offerUpdate() async {
    final u = await checkUpdate();
    if (u != null && mounted) setState(() => _update = u);
  }

  Widget _updateBar((String, String) u) => Material(
        color: const Color(0xFF0F1C33),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(children: [
            const Icon(Icons.system_update_rounded, color: _accent),
            const SizedBox(width: 12),
            Expanded(child: Text('새 버전 ${u.$1}이 있습니다')),
            TextButton(
                onPressed: () => setState(() => _update = null), child: const Text('나중에')),
            TextButton(
              onPressed: () {
                setState(() => _update = null);
                openUrl(u.$2);
              },
              child: const Text('받기'),
            ),
          ]),
        ),
      );

  void _resort() {
    setState(() => _all = sortChannels(_base, _favs, _played, (c) => c.id));
    _syncChannels();
  }

  /// 목록에서 눌러 재생한 채널만 위로 (앞/뒤 넘기기는 순서를 바꾸지 않는다).
  Future<void> _play(Channel c) async {
    handler.playChannel(c);
    _played = [c.id, ..._played.where((id) => id != c.id)];
    _resort();
    await _recent.save(_played);
  }

  /// 앞/뒤 넘기기용: 전체 채널을 화면 순서대로 handler에 넘긴다.
  void _syncChannels() {
    handler.channels = _all;
    handler.playbackState.add(handler.playbackState.value); // 넘기기 버튼 활성 상태 갱신
  }

  Future<void> _toggleFav(String id) async {
    await _fav.toggle(id);
    _favs = await _fav.load();
    _resort();
  }

  int _taps = 0;
  DateTime _lastTap = DateTime(2000);
  final _announce = Announce();

  void _titleTap() {
    final n = DateTime.now();
    _taps = n.difference(_lastTap) < const Duration(seconds: 1) ? _taps + 1 : 1;
    _lastTap = n;
    if (_taps < 7) return;
    _taps = 0;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LogPage()));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          // 숨은 기능: 제목을 연달아(탭 사이 1초 이내) 7번 탭하면 진단 로그
          title: GestureDetector(
            onTap: _titleTap,
            child: const Row(children: [
              Icon(Icons.radio, color: _accent),
              SizedBox(width: 8),
              Text('JH 라디오', style: TextStyle(fontWeight: FontWeight.w800)),
            ]),
          ),
          actions: [
            if (Platform.isAndroid)
              IconButton(
                tooltip: handler.announce ? '음성 안내 끄기' : '음성 안내 켜기',
                icon: Icon(handler.announce
                    ? Icons.record_voice_over_rounded
                    : Icons.voice_over_off_rounded),
                color: handler.announce ? _accent : _text4,
                onPressed: () {
                  setState(() => handler.announce = !handler.announce);
                  _announce.save(handler.announce);
                },
              ),
          ],
        ),
        body: Column(children: [
          if (_update case final u?) _updateBar(u),
          Expanded(
            child: StreamBuilder<PlaybackState>(
              stream: handler.playbackState,
              builder: (context, snap) {
                final playing = snap.data?.playing ?? false;
                if (_all.isEmpty) {
                  return const Center(
                      child: Text('로딩...', style: TextStyle(color: _text4)));
                }
                return ListView.builder(
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: _all.length,
                  itemBuilder: (context, i) => _tile(_all[i], playing),
                );
              },
            ),
          ),
        ]),
        bottomNavigationBar: const MiniPlayer(),
      );

  Widget _tile(Channel c, bool playing) {
    final isCurrent = c == handler.current;
    final fav = _favs.contains(c.id);
    return Material(
      key: ValueKey(c.id),
      color: isCurrent ? const Color(0xFF10213B) : _bg,
      child: InkWell(
        onTap: () => isCurrent ? showPlayer(context) : _play(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            StationArt(channel: c, size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            // 재생 중인 채널만 또렷하게, 나머지는 살짝 흐리게
                            color: isCurrent && playing
                                ? Colors.white
                                : isCurrent
                                    ? Colors.white60
                                    : _text3)),
                  ),
                  if (isCurrent && playing) ...[
                    const SizedBox(width: 8),
                    _onAirBadge(small: true),
                  ],
                ]),
                const SizedBox(height: 2),
                NowProgram(
                  channel: c,
                  builder: (context, p, next) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p?.title ?? ' ',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _text2, fontSize: 13)),
                        if (p != null)
                          Text(
                              [
                                if (p.host.isNotEmpty) 'DJ ${p.host}',
                                '${_hm(p.start)}–${_hm(p.end)}',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: _text4, fontSize: 12)),
                        if (isCurrent && next != null)
                          Text('다음 · ${_progLine(next)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: _text5, fontSize: 12)),
                      ]),
                ),
              ]),
            ),
            IconButton(
              icon: Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: fav ? const Color(0xFFFCD34D) : _text4),
              onPressed: () => _toggleFav(c.id),
            ),
            if (hasSchedule(c))
              IconButton(
                icon: const Icon(Icons.calendar_month_outlined, color: _text4),
                tooltip: '편성표',
                onPressed: () => openSchedule(context, c),
              ),
          ]),
        ),
      ),
    );
  }
}

// ---------- 하단 미니 플레이어 ----------

String _status(Channel c) =>
    handler.error != null ? '불러올 수 없음: ${handler.error}' : c.name;

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) => StreamBuilder<PlaybackState>(
        stream: handler.playbackState,
        builder: (context, snap) {
          final c = handler.current;
          if (c == null) return const SizedBox.shrink();
          final playing = snap.data?.playing ?? false;
          return Material(
            color: const Color(0xFF0F1C33),
            child: SafeArea(
              top: false,
              child: InkWell(
                onTap: () => showPlayer(context),
                child: NowProgram(
                  channel: c,
                  builder: (context, p, next) => Column(mainAxisSize: MainAxisSize.min, children: [
                    LinearProgressIndicator(
                      value: p == null ? 0 : _progress(p, clock.value),
                      minHeight: 2,
                      color: _accent,
                      backgroundColor: _track,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                      child: Row(children: [
                        StationArt(channel: c, size: 44),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(p?.title ?? c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: playing ? Colors.white : Colors.white60)),
                            Text(_status(c),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: handler.error != null ? _onAirRed : playing ? _text3 : _text5)),
                          ]),
                        ),
                        if (Platform.isAndroid)
                          IconButton(
                            icon: const Icon(Icons.music_note_rounded),
                            tooltip: '노래 찾기',
                            onPressed: () => identifySong(context),
                          ),
                        _skipButton(-1, 28),
                        IconButton(
                          iconSize: 32,
                          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                          onPressed: playing ? handler.pause : handler.play,
                        ),
                        _skipButton(1, 28),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
          );
        },
      );
}

/// 전체 채널 사이 앞(-1)/뒤(+1) 넘기기.
Widget _skipButton(int d, double size) => IconButton(
      iconSize: size,
      visualDensity: VisualDensity.compact,
      tooltip: d > 0 ? '다음 채널' : '이전 채널',
      icon: Icon(d > 0 ? Icons.skip_next_rounded : Icons.skip_previous_rounded),
      onPressed: handler.channels.isEmpty
          ? null
          : (d > 0 ? handler.skipToNext : handler.skipToPrevious),
    );

// ---------- 노래 찾기 (Android: Shazam → 구글 노래 검색) ----------

Future<void> identifySong(BuildContext context) async {
  final opened = await songChannel.invokeMethod<String>('identify');
  if (opened == null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Shazam이나 구글 앱이 없어 노래 찾기를 열 수 없습니다')));
  }
}

// ---------- 전체 화면 플레이어 ----------

void showPlayer(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PlayerSheet(),
    );

Widget _onAirBadge({bool small = false}) => Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 10, vertical: small ? 2 : 4),
      decoration: BoxDecoration(color: _onAirRed, borderRadius: BorderRadius.circular(4)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: small ? 6 : 8, color: Colors.white),
        SizedBox(width: small ? 4 : 6),
        Text('ON AIR',
            style: TextStyle(
                fontSize: small ? 10 : 12, fontWeight: FontWeight.w800, color: Colors.white)),
      ]),
    );

class PlayerSheet extends StatelessWidget {
  const PlayerSheet({super.key});

  @override
  Widget build(BuildContext context) => StreamBuilder<PlaybackState>(
        stream: handler.playbackState,
        builder: (context, snap) {
          final c = handler.current;
          if (c == null) return const SizedBox.shrink();
          final playing = snap.data?.playing ?? false;
          final colors = _colorsOf(c);
          final art = math.min(MediaQuery.sizeOf(context).width - 64, 320.0);
          return Container(
            height: MediaQuery.sizeOf(context).height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [colors[0].withValues(alpha: 0.55), _bg, _bg],
              ),
            ),
            child: NowProgram(
              channel: c,
              builder: (context, p, next) => Column(children: [
                Row(children: [
                  IconButton(
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Spacer(),
                  if (playing && handler.error == null) _onAirBadge(),
                  const SizedBox(width: 16),
                ]),
                const Spacer(),
                Container(
                  decoration: BoxDecoration(boxShadow: [
                    BoxShadow(color: colors[0].withValues(alpha: 0.5), blurRadius: 40)
                  ]),
                  child: StationArt(channel: c, size: art),
                ),
                const SizedBox(height: 32),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(children: [
                    Text(p?.title ?? c.name,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(_status(c),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: handler.error != null ? _onAirRed : _text3)),
                    const SizedBox(height: 24),
                    if (p != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _progress(p, clock.value),
                          minHeight: 4,
                          color: Colors.white,
                          backgroundColor: _text5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(children: [
                        Text(_hm(p.start),
                            style: const TextStyle(color: _text3, fontSize: 12)),
                        const Spacer(),
                        Text(_hm(p.end),
                            style: const TextStyle(color: _text3, fontSize: 12)),
                      ]),
                    ],
                    if (next != null) ...[
                      const SizedBox(height: 12),
                      Text('다음 · ${_progLine(next)}',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _text5, fontSize: 13)),
                    ],
                  ]),
                ),
                const SizedBox(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(
                    iconSize: 32,
                    icon: const Icon(Icons.stop_rounded),
                    onPressed: () {
                      handler.stop();
                      Navigator.pop(context);
                    },
                  ),
                  const SizedBox(width: 8),
                  _skipButton(-1, 36),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    iconSize: 48,
                    style: IconButton.styleFrom(
                        backgroundColor: Colors.white, foregroundColor: Colors.black),
                    icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                    onPressed: playing ? handler.pause : handler.play,
                  ),
                  const SizedBox(width: 8),
                  _skipButton(1, 36),
                  const SizedBox(width: 8),
                  IconButton(
                    iconSize: 28,
                    icon: const Icon(Icons.calendar_month_outlined),
                    onPressed: !hasSchedule(c) ? null : () => openSchedule(context, c),
                  ),
                ]),
                if (Platform.isAndroid) ...[
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: _text4),
                        shape: const StadiumBorder()),
                    onPressed: () => identifySong(context),
                    icon: const Icon(Icons.music_note_rounded),
                    label: const Text('지금 나오는 노래 찾기'),
                  ),
                ],
                const Spacer(flex: 2),
              ]),
            ),
          );
        },
      );
}

// ---------- 편성표 (오늘 하루 전체) ----------

void openSchedule(BuildContext context, Channel c) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SchedulePage(channel: c)));

class SchedulePage extends StatefulWidget {
  final Channel channel;
  const SchedulePage({super.key, required this.channel});
  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  final _curKey = GlobalKey();
  bool _scrolled = false;

  Widget _row(Program p, {required bool past}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 56,
            child: Text(_hm(p.start),
                style: TextStyle(color: past ? _text5 : _text2)),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _TitleLink(p, TextStyle(fontSize: 15, color: past ? _text5 : Colors.white)),
              if (p.host.isNotEmpty)
                Text('DJ ${p.host}',
                    style: TextStyle(fontSize: 12, color: past ? _text5 : _text4)),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Row(children: [
            StationArt(channel: widget.channel, size: 32),
            const SizedBox(width: 12),
            Expanded(child: Text('${widget.channel.name} 편성표', overflow: TextOverflow.ellipsis)),
          ]),
        ),
        body: ValueListenableBuilder(
          valueListenable: clock,
          builder: (context, now, _) => FutureBuilder<List<Program>>(
            future: scheduleOf(widget.channel),
            builder: (context, snap) {
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              // 오늘 하루 전체 (자정을 넘겨 이어지는 프로그램 포함)
              final today = DateTime(now.year, now.month, now.day);
              final list = snap.data!
                  .where((p) =>
                      p.end.isAfter(today) &&
                      p.start.isBefore(today.add(const Duration(days: 1))))
                  .toList();
              if (list.isEmpty) return const Center(child: Text('편성표 정보 없음'));
              final cur = currentProgram(list, now);
              // 처음 열 때 한 번, 방송 중인 프로그램이 보이도록 스크롤
              if (!_scrolled) {
                _scrolled = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  final ctx = _curKey.currentContext;
                  if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.3);
                });
              }
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(children: [
                  for (final p in list)
                    p == cur
                        ? _OnAirCard(key: _curKey, program: p, channel: widget.channel, now: now)
                        : _row(p, past: p.end.isBefore(now)),
                ]),
              );
            },
          ),
        ),
      );
}

/// 프로그램명. 홈페이지가 있으면 눌러서 열고 아이콘을 붙인다. 없으면 그냥 글자.
class _TitleLink extends StatelessWidget {
  final Program p;
  final TextStyle style;
  const _TitleLink(this.p, this.style);

  @override
  Widget build(BuildContext context) {
    final home = p.home;
    if (home == null) return Text(p.title, style: style);
    return InkWell(
      onTap: () => openUrl(Platform.isAndroid ? p.homeMobile ?? mobileHome(home) : home),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: p.title, style: style),
        WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(Icons.open_in_new, size: (style.fontSize ?? 15) - 2, color: _text3))),
      ])),
    );
  }
}

class _OnAirCard extends StatelessWidget {
  final Program program;
  final Channel channel;
  final DateTime now;
  const _OnAirCard(
      {super.key, required this.program, required this.channel, required this.now});

  @override
  Widget build(BuildContext context) => StreamBuilder<PlaybackState>(
        stream: handler.playbackState,
        builder: (context, snap) {
          final colors = _colorsOf(channel);
          final listening = channel == handler.current && (snap.data?.playing ?? false);
          return Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(colors: [
                colors[0].withValues(alpha: 0.45),
                colors[1].withValues(alpha: 0.15),
              ]),
              border: Border.all(color: colors[1].withValues(alpha: 0.6)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                _onAirBadge(),
                const SizedBox(width: 8),
                Text('${_hm(program.start)} – ${_hm(program.end)}',
                    style: const TextStyle(color: _text2)),
                const Spacer(),
              ]),
              const SizedBox(height: 10),
              _TitleLink(program, const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
              if (program.host.isNotEmpty)
                Text('DJ ${program.host}', style: const TextStyle(color: _text2)),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _progress(program, now),
                  minHeight: 4,
                  color: Colors.white,
                  backgroundColor: _text5,
                ),
              ),
              const SizedBox(height: 4),
              Text('${program.end.difference(now).inMinutes}분 남음',
                  style: const TextStyle(color: _text3, fontSize: 12)),
              if (!listening) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.white, foregroundColor: Colors.black),
                  onPressed: () => handler.playChannel(channel),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('지금 듣기'),
                ),
              ],
            ]),
          );
        },
      );
}

// ---------- 진단 로그 (제목 7번 탭) ----------

class LogPage extends StatelessWidget {
  const LogPage({super.key});

  @override
  Widget build(BuildContext context) {
    // 순환된 이전 파일(.1)까지 이어서, 최근 2000줄 (최근 것이 위)
    final old = File('${logFile.path}.1');
    final text = (old.existsSync() ? old.readAsStringSync() : '') +
        (logFile.existsSync() ? logFile.readAsStringSync() : '');
    final lines = text.split('\n').reversed.take(2000).join('\n');
    return Scaffold(
      appBar: AppBar(title: const Text('진단 로그'), actions: [
        IconButton(
          icon: const Icon(Icons.copy_rounded),
          tooltip: '복사 (최근 2000줄)', // 전체(최대 4MB)는 Android 클립보드 한도(~1MB)를 넘는다
          onPressed: () => Clipboard.setData(ClipboardData(text: lines)),
        ),
      ]),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SelectableText(lines, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
      ),
    );
  }
}
