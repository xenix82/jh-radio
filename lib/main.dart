// ignore_for_file: experimental_member_use  (audio_session의 AudioDeviceType)
import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show File, Platform;
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        FilteringTextInputFormatter,
        SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'audio_handler.dart';
import 'banner.dart';
import 'channel.dart';
import 'favorites.dart';
import 'log.dart';
import 'reserve.dart';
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

/// 화면과 상관없이 채널 목록(내 순서)과 설정을 핸들러에 채운다: Android Auto는 화면 없이 켠다.
Future<void> _loadHandler() async {
  final all = await loadChannels();
  handler.channels = sortChannels(
    all,
    await Favorites().load(),
    await ChannelOrder().load(),
    (c) => c.id,
  );
  handler.announce = await announcePref.load();
  handler.exitOnUnplug = await exitOnUnplugPref.load();
  handler.lastId = await lastChannelPref.load();
}

/// 예약 시간이 되어 앱이 열렸다면(Android): 정해 둔 채널을 켠다. 가져갈 것이 없으면 아무 일도 없다.
Future<void> checkReserve() async {
  refreshNextReserve(); // 헤더/설정의 "다음 예약"
  final s = await songChannel.invokeMethod<String>('reserveTake');
  if (s == null) return;
  final j = jsonDecode(s) as Map<String, dynamic>;
  await handler.ready;
  final c = handler.channels.where((c) => c.id == j['ch']).firstOrNull;
  if (c == null) return log('reserve: 채널 없음 ${j['ch']}');
  await handler.playReserved(c, j['vol'] as int);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  handler = Platform.isAndroid
      ? await AudioService.init(
          builder: RadioHandler.new,
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'moonlight.playback',
            androidNotificationChannelName: '라디오 재생',
            androidNotificationIcon:
                'drawable/ic_stat_radio', // 단색이어야 상태표시줄에 보인다
          ),
        )
      : RadioHandler(); // ponytail: Windows는 audio_service 미지원, 미디어 키/트레이는 추후
  Timer.periodic(
    const Duration(minutes: 1),
    (_) => clock.value = DateTime.now(),
  );
  handler.ready = _loadHandler();
  handler.describe = describeChannel;
  if (Platform.isAndroid) {
    // 앱이 이미 떠 있을 때(Kotlin onNewIntent)와 켜질 때/돌아올 때 확인
    songChannel.setMethodCallHandler((call) async {
      if (call.method == 'fired') await checkReserve();
    });
    AppLifecycleListener(onResume: checkReserve);
    checkReserve();
  }
  clock.addListener(handler.refreshMediaItem); // 프로그램이 바뀌면 알림도 바뀐다
  // 이어폰/헤드폰 연결이 끊기면(유선 뽑힘, 블루투스 끊김) 소리가 스피커로 새지 않게 재생을 끝내고 앱 종료
  if (Platform.isAndroid) {
    AudioSession.instance.then((s) {
      s.becomingNoisyEventStream.listen(
        (_) => handler.onBecomingNoisy(),
      ); // 유선 등
      // 블루투스는 위 신호가 안 오는 기기가 있어(실측) 연결된 출력 기기가 사라지는 것을 직접 본다.
      // 통화용(SCO)은 통화가 끝날 때 사라지므로 제외.
      s.devicesChangedEventStream.listen((e) {
        const gone = {
          AudioDeviceType.bluetoothA2dp,
          AudioDeviceType.wiredHeadset,
          AudioDeviceType.wiredHeadphones,
          AudioDeviceType.usbAudio,
        };
        final d = e.devicesRemoved.where(
          (d) => d.isOutput && gone.contains(d.type),
        );
        if (d.isNotEmpty) {
          log('output removed: ${d.map((d) => d.type.name).join(',')}');
          handler.onBecomingNoisy();
        }
      });
    });
  }
  AppLifecycleListener(onStateChange: (s) => log('app $s')); // 화면 꺼짐/앱 전환 추정용
  runApp(
    MaterialApp(
      title: '달빛 라디오',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        // Windows 기본(Segoe UI)은 한글이 없어 섞여 보인다 → 맑은 고딕. Android는 시스템 기본.
        fontFamily: Platform.isWindows ? 'Malgun Gothic' : null,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accent,
          brightness: Brightness.dark,
          surface: _bg,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: _bg,
          scrolledUnderElevation: 0,
        ),
      ),
      home: const ChannelListPage(),
    ),
  );
}

// ---------- 편성표 캐시: 30분(정각/30분)마다 새로 받는다. HTML 통째로 받는 CBS/TBS/BBS는 3시간 ----------

final _sched = <String, (String, Future<List<Program>>)>{};
final _lastGood = <String, List<Program>>{};
final _failedAt = <String, DateTime>{};

Future<List<Program>> scheduleOf(Channel c) {
  final n = DateTime.now();
  final every = const {'cbs', 'tbs', 'bbs'}.contains(_station(c)) ? 180 : 30;
  final slot =
      '${n.year}${n.month}${n.day}-${(n.hour * 60 + n.minute) ~/ every}';
  final hit = _sched[c.id];
  final failed = _failedAt[c.id];
  final retryNow =
      failed != null && n.difference(failed) > const Duration(minutes: 2);
  if (hit != null && hit.$1 == slot && !retryNow) return hit.$2;
  _failedAt.remove(c.id); // 재시도는 한 번만: 받는 동안 다시 부르면 위의 캐시를 돌려준다
  // 실패하면 마지막으로 받은 편성표를 계속 쓰고, 2분 뒤 다시 받는다.
  final f = fetchSchedule(c, n).then(
    (l) {
      _failedAt.remove(c.id);
      return _lastGood[c.id] = l;
    },
    onError: (_) {
      _failedAt[c.id] = DateTime.now();
      return _lastGood[c.id] ?? <Program>[];
    },
  );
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
      builder: (context, snap) => builder(
        context,
        currentProgram(snap.data ?? const [], now),
        nextProgram(snap.data ?? const [], now),
      ),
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
          child: Stack(
            fit: StackFit.expand,
            children: [
              url == null
                  ? _colorTile()
                  : Container(
                      color: Colors.white, // 로고는 흰 바탕에
                      padding: p?.image == null
                          ? EdgeInsets.all(size * 0.12)
                          : null,
                      child: Image.network(
                        url,
                        fit: p?.image == null ? BoxFit.contain : BoxFit.cover,
                        errorBuilder: (_, _, _) => _colorTile(),
                      ),
                    ),
            ],
          ),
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
            end: Alignment.bottomRight,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _station(channel).toUpperCase(),
                  style: TextStyle(
                    fontSize: size * 0.24,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: size * 0.13, color: _text2),
                ),
              ],
            ),
          ],
        ),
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
  final _order = ChannelOrder();
  List<Channel> _base = []; // channels.json 순서
  List<Channel> _all = []; // 화면 순서: 즐겨찾기 먼저, 각 그룹은 내가 정한 순서
  Set<String> _favs = {};
  List<String> _saved = []; // 내가 정한 순서 (id)

  @override
  void initState() {
    super.initState();
    () async {
      _base = await loadChannels();
      _favs = await _fav.load();
      _saved = await _order.load();
      await handler.ready; // 설정은 여기서 읽힌다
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
      child: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: _accent),
          const SizedBox(width: 12),
          Expanded(child: Text('새 버전 ${u.$1}이 있습니다')),
          TextButton(
            onPressed: () => setState(() => _update = null),
            child: const Text('나중에'),
          ),
          TextButton(
            onPressed: () {
              setState(() => _update = null);
              openUrl(u.$2);
            },
            child: const Text('받기'),
          ),
        ],
      ),
    ),
  );

  void _resort() {
    setState(() => _all = sortChannels(_base, _favs, _saved, (c) => c.id));
    _syncChannels();
  }

  /// 길게 눌러 끌어 옮기기. 즐겨찾기 묶음 경계를 넘으면 정렬이 도로 묶음 안으로 되돌린다.
  Future<void> _reorder(int from, int to) async {
    final l = [..._all]; // onReorderItem: to는 이미 빼낸 뒤 기준
    l.insert(to, l.removeAt(from));
    _saved = [for (final c in l) c.id];
    _resort();
    await _order.save(_saved);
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

  void _titleTap() {
    final n = DateTime.now();
    _taps = n.difference(_lastTap) < const Duration(seconds: 1) ? _taps + 1 : 1;
    _lastTap = n;
    if (_taps < 7) return;
    _taps = 0;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const LogPage()));
  }

  /// 상단 도트 그림 + 앱 이름 + 설정. 낮은 창에서는 그림 높이를 화면의 32%로 제한한다.
  Widget _header(BuildContext context) {
    const shadow = [
      Shadow(blurRadius: 4),
      Shadow(offset: Offset(0, 1), blurRadius: 2),
    ];
    final size = MediaQuery.sizeOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: bannerWall,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: math.min(size.width * bannerAspect, size.height * 0.32),
            child: Stack(
              fit: StackFit.expand,
              children: [
                StreamBuilder<PlaybackState>(
                  stream: handler.playbackState,
                  builder: (context, snap) =>
                      NightBanner(playing: snap.data?.playing ?? false),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  // 숨은 기능: 제목을 연달아(탭 사이 1초 이내) 7번 탭하면 진단 로그
                  child: Row(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _titleTap,
                        child: const Padding(
                          padding: EdgeInsets.fromLTRB(14, 10, 6, 10),
                          child: Text(
                            '달빛 라디오',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              shadows: shadow,
                            ),
                          ),
                        ),
                      ),
                      const _SleepChip(),
                      if (Platform.isAndroid) const _ReserveChip(),
                    ],
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  child: IconButton(
                    tooltip: '설정',
                    icon: const Icon(Icons.settings_rounded, shadows: shadow),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SettingsPage()),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        _header(context),
        if (_update case final u?) _updateBar(u),
        const _ControlBar(), // 목록 위에 고정: 듣는 채널이 스크롤로 사라져도 조작할 수 있게
        Expanded(
          child: StreamBuilder<PlaybackState>(
            stream: handler.playbackState,
            builder: (context, snap) {
              final playing = snap.data?.playing ?? false;
              if (_all.isEmpty) {
                return const Center(
                  child: Text('로딩...', style: TextStyle(color: _text4)),
                );
              }
              return ReorderableListView.builder(
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: _all.length,
                onReorderItem: _reorder,
                buildDefaultDragHandles: false, // Windows의 기본 손잡이는 편성표 버튼을 가린다
                itemBuilder: (context, i) =>
                    ReorderableDelayedDragStartListener(
                      key: ValueKey(_all[i].id),
                      index: i, // 길게 눌러 끈다
                      child: _tile(_all[i], playing),
                    ),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _tile(Channel c, bool playing) {
    final isCurrent = c == handler.current;
    final fav = _favs.contains(c.id);
    return Material(
      key: ValueKey(c.id),
      color: isCurrent ? const Color(0xFF10213B) : _bg,
      child: InkWell(
        onTap: () => isCurrent ? showPlayer(context) : handler.playChannel(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              StationArt(channel: c, size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            c.name,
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
                                  : _text3,
                            ),
                          ),
                        ),
                        if (isCurrent && playing) ...[
                          const SizedBox(width: 8),
                          _onAirBadge(small: true),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    NowProgram(
                      channel: c,
                      builder: (context, p, next) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p?.title ?? ' ',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _text2, fontSize: 13),
                          ),
                          if (p != null)
                            Text(
                              [
                                if (p.host.isNotEmpty) 'DJ ${p.host}',
                                '${_hm(p.start)}–${_hm(p.end)}',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _text4,
                                fontSize: 12,
                              ),
                            ),
                          if (isCurrent && next != null)
                            Text(
                              '다음 · ${_progLine(next)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _text5,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(
                  fav ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: fav ? const Color(0xFFFCD34D) : _text4,
                ),
                onPressed: () => _toggleFav(c.id),
              ),
              if (hasSchedule(c))
                IconButton(
                  icon: const Icon(
                    Icons.calendar_month_outlined,
                    color: _text4,
                  ),
                  tooltip: '편성표',
                  onPressed: () => openSchedule(context, c),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- 설정 ----------

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _repo = 'https://github.com/xenix82/moonlight-radio';
  late final _info = PackageInfo.fromPlatform();

  Widget _switch(String title, String sub, bool v, void Function(bool) on) =>
      SwitchListTile(
        title: Text(title),
        subtitle: Text(sub),
        value: v,
        onChanged: (x) => setState(() => on(x)),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('설정')),
    body: ListView(
      children: [
        ValueListenableBuilder(
          valueListenable: handler.sleepAt,
          builder: (context, t, _) => ListTile(
            leading: const Icon(Icons.bedtime_outlined),
            title: const Text('잠들면 끄기'),
            subtitle: Text(t == null ? '정한 시간이 되면 라디오를 꺼 드려요' : sleepLeft(t)),
            onTap: () => pickSleep(context),
          ),
        ),
        if (Platform.isAndroid) ...[
          ListTile(
            leading: const Icon(Icons.alarm),
            title: const Text('정해진 시간에 켜기'),
            subtitle: ValueListenableBuilder(
              valueListenable: nextReserve,
              builder: (context, n, _) =>
                  Text(reserveSummary(n, handler.channels, DateTime.now())),
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ReservePage(channels: handler.channels),
              ),
            ),
          ),
          _switch(
            '채널 읽어주기',
            '화면이 꺼진 채 넘기면 채널명과 프로그램명을 말해줘요',
            handler.announce,
            (v) {
              handler.announce = v;
              announcePref.save(v);
            },
          ),
          _switch(
            '이어폰 뽑으면 끄기',
            '이어폰·헤드폰·블루투스가 끊기면 스피커로 새지 않게 앱을 꺼요',
            handler.exitOnUnplug,
            (v) {
              handler.exitOnUnplug = v;
              exitOnUnplugPref.save(v);
            },
          ),
        ],
        const ListTile(
          leading: Icon(Icons.swap_vert_rounded),
          title: Text('채널 순서'),
          subtitle: Text('목록에서 채널을 길게 눌러 끌면 순서를 바꿀 수 있습니다. 즐겨찾기 채널이 항상 위에 옵니다'),
        ),
        const Divider(),
        FutureBuilder(
          future: _info,
          builder: (context, snap) => ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('버전'),
            subtitle: Text(snap.data?.version ?? ''),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.code_rounded),
          title: const Text('GitHub'),
          subtitle: const Text(_repo),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => openUrl(_repo),
        ),
      ],
    ),
  );
}

// ---------- 슬립 타이머 ----------

/// 슬립 타이머 고르기: 15~120분, 지금 프로그램이 끝날 때까지, 직접 입력, 끄기.
Future<void> pickSleep(BuildContext context) async {
  const off = -1, untilEnd = -2, custom = -3;
  final r = await showDialog<int>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('잠들면 끄기'),
      children: [
        for (final m in const [15, 30, 60, 90, 120])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, m),
            child: Text('$m분 뒤 종료'),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, untilEnd),
          child: const Text('지금 프로그램이 끝날 때까지'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, custom),
          child: const Text('직접 입력'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, off),
          child: const Text('끄기'),
        ),
      ],
    ),
  );
  if (r == null) return; // 취소
  if (r == off) return handler.setSleepAt(null);
  if (r > 0) return handler.setSleep(Duration(minutes: r));
  if (r == untilEnd) {
    final c = handler.current;
    final p = c == null
        ? null
        : currentProgram(await scheduleOf(c), DateTime.now());
    if (p != null) return handler.setSleepAt(p.end);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(c == null ? '재생 중일 때만 쓸 수 있습니다' : '편성표가 없어 쓸 수 없습니다'),
        ),
      );
    }
    return;
  }
  final saved = await sleepCustomPref.load() ?? 45;
  if (!context.mounted) return;
  final ctl = TextEditingController(text: '$saved');
  final m = await showDialog<int>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('몇 분 뒤에 끌까요?'),
      content: TextField(
        controller: ctl,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(suffixText: '분 (1~720)'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('취소')),
        FilledButton(
          onPressed: () {
            final v = int.tryParse(ctl.text.trim());
            if (v != null && v >= 1 && v <= 720) Navigator.pop(c, v);
          },
          child: const Text('확인'),
        ),
      ],
    ),
  );
  if (m == null) return;
  await sleepCustomPref.save(m);
  handler.setSleep(Duration(minutes: m));
}

const _chipShadow = [
  Shadow(blurRadius: 4),
  Shadow(offset: Offset(0, 1), blurRadius: 2),
];

/// 제목 옆: 켜진 "정해진 시간에 켜기"가 있으면 다음 시각 (누르면 설정 화면). Android만.
class _ReserveChip extends StatelessWidget {
  const _ReserveChip();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: clock, // 자정이 지나면 '내일'이 '07:00'으로
    builder: (context, now, _) => ValueListenableBuilder<NextReserve?>(
      valueListenable: nextReserve,
      builder: (context, n, _) => n == null
          ? const SizedBox.shrink()
          : InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ReservePage(channels: handler.channels),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.alarm,
                      size: 20,
                      color: _text2,
                      shadows: _chipShadow,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      nextTimeLabel(n.at, now),
                      style: const TextStyle(
                        fontSize: 12,
                        color: _text2,
                        shadows: _chipShadow,
                      ),
                    ),
                  ],
                ),
              ),
            ),
    ),
  );
}

/// 플레이어 화면 위쪽의 슬립 타이머 단추: 켜져 있으면 남은 시간도 보인다. 누르면 고르기.
class _SleepChip extends StatelessWidget {
  const _SleepChip();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: clock, // 1분마다 남은 시간 갱신
    builder: (context, _, _) => ValueListenableBuilder<DateTime?>(
      valueListenable: handler.sleepAt,
      builder: (context, t, _) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => pickSleep(context),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.bedtime_outlined,
                size: 20,
                color: t == null ? _text3 : _text2,
                shadows: _chipShadow,
              ),
              if (t != null) ...[
                const SizedBox(width: 4),
                Text(
                  sleepLeft(t),
                  style: const TextStyle(
                    fontSize: 12,
                    color: _text2,
                    shadows: _chipShadow,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

// ---------- 하단 미니 플레이어 ----------

String _status(Channel c) =>
    handler.error != null ? '불러올 수 없음: ${handler.error}' : c.name;

/// 목록 위에 고정된 조작 줄 (듣는 채널이 있을 때만).
class _ControlBar extends StatelessWidget {
  const _ControlBar();

  @override
  Widget build(BuildContext context) => StreamBuilder<PlaybackState>(
    stream: handler.playbackState,
    builder: (context, snap) {
      final c = handler.current;
      final playing = snap.data?.playing ?? false;
      return Material(
        color: const Color(0xFF0F1C33),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _skipButton(-1, 28),
                IconButton(
                  iconSize: 32,
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                  onPressed: playing ? handler.pause : handler.play,
                ),
                _skipButton(1, 28),
                if (Platform.isAndroid)
                  IconButton(
                    icon: const Icon(Icons.music_note_rounded),
                    tooltip: '노래 찾기',
                    onPressed: c == null ? null : () => identifySong(context),
                  ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: '종료',
                  onPressed: handler.quit,
                ),
              ],
            ),
            // 지금 프로그램이 얼마나 지났나 (듣는 채널이 없으면 빈 막대)
            if (c == null)
              const LinearProgressIndicator(
                value: 0,
                minHeight: 3,
                color: _accent,
                backgroundColor: _track,
              )
            else
              NowProgram(
                channel: c,
                builder: (context, p, next) => LinearProgressIndicator(
                  value: p == null ? 0 : _progress(p, clock.value),
                  minHeight: 3,
                  color: _accent,
                  backgroundColor: _track,
                ),
              ),
          ],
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
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Shazam이나 구글 앱이 없어 노래 찾기를 열 수 없습니다')),
    );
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
  padding: EdgeInsets.symmetric(
    horizontal: small ? 6 : 10,
    vertical: small ? 2 : 4,
  ),
  decoration: BoxDecoration(
    color: _onAirRed,
    borderRadius: BorderRadius.circular(4),
  ),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: small ? 6 : 8, color: Colors.white),
      SizedBox(width: small ? 4 : 6),
      Text(
        'ON AIR',
        style: TextStyle(
          fontSize: small ? 10 : 12,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    ],
  ),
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
          builder: (context, p, next) => Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 32,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Spacer(),
                  const _SleepChip(),
                  const SizedBox(width: 8),
                  if (playing && handler.error == null) _onAirBadge(),
                  const SizedBox(width: 16),
                ],
              ),
              const Spacer(),
              Container(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: colors[0].withValues(alpha: 0.5),
                      blurRadius: 40,
                    ),
                  ],
                ),
                child: StationArt(channel: c, size: art),
              ),
              const SizedBox(height: 32),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  children: [
                    Text(
                      p?.title ?? c.name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _status(c),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: handler.error != null ? _onAirRed : _text3,
                      ),
                    ),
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
                      Row(
                        children: [
                          Text(
                            _hm(p.start),
                            style: const TextStyle(color: _text3, fontSize: 12),
                          ),
                          const Spacer(),
                          Text(
                            _hm(p.end),
                            style: const TextStyle(color: _text3, fontSize: 12),
                          ),
                        ],
                      ),
                    ],
                    if (next != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        '다음 · ${_progLine(next)}',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _text5, fontSize: 13),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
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
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                    ),
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                    onPressed: playing ? handler.pause : handler.play,
                  ),
                  const SizedBox(width: 8),
                  _skipButton(1, 36),
                  const SizedBox(width: 8),
                  IconButton(
                    iconSize: 28,
                    icon: const Icon(Icons.calendar_month_outlined),
                    onPressed: !hasSchedule(c)
                        ? null
                        : () => openSchedule(context, c),
                  ),
                ],
              ),
              if (Platform.isAndroid) ...[
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: _text4),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => identifySong(context),
                  icon: const Icon(Icons.music_note_rounded),
                  label: const Text('지금 나오는 노래 찾기'),
                ),
              ],
              if (c.sms != null) _SmsJoin(c),
              const Spacer(flex: 2),
            ],
          ),
        ),
      );
    },
  );
}

/// 문자 참여: Android는 누르면 문자 앱(받는 사람에 번호), Windows는 번호만 보여 준다. 유료임을 항상 같이 적는다.
class _SmsJoin extends StatelessWidget {
  final Channel c;
  const _SmsJoin(this.c);

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await songChannel.invokeMethod<bool>('sms', c.sms);
    if (ok == true) return;
    await Clipboard.setData(ClipboardData(text: c.sms!)); // 문자 앱이 없으면 번호만 복사
    messenger.showSnackBar(SnackBar(content: Text('${c.sms} 번호를 복사했습니다')));
  }

  @override
  Widget build(BuildContext context) {
    final fee = c.smsFee ?? '정보이용료가 붙을 수 있습니다';
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (Platform.isAndroid)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: _text4),
                shape: const StadiumBorder(),
              ),
              onPressed: () => _open(context),
              icon: const Icon(Icons.sms_outlined),
              label: Text('문자 참여  ${c.sms}'),
            )
          else
            Text(
              '문자 참여  ${c.sms}',
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
          const SizedBox(height: 6),
          Text(
            '유료 · $fee',
            style: const TextStyle(color: _text4, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

// ---------- 편성표 (오늘 하루 전체) ----------

void openSchedule(BuildContext context, Channel c) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => SchedulePage(channel: c)));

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
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 56,
          child: Text(
            _hm(p.start),
            style: TextStyle(color: past ? _text5 : _text2),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _TitleLink(
                p,
                TextStyle(fontSize: 15, color: past ? _text5 : Colors.white),
              ),
              if (p.host.isNotEmpty)
                Text(
                  'DJ ${p.host}',
                  style: TextStyle(fontSize: 12, color: past ? _text5 : _text4),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Row(
        children: [
          StationArt(channel: widget.channel, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${widget.channel.name} 편성표',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
    body: ValueListenableBuilder(
      valueListenable: clock,
      builder: (context, now, _) => FutureBuilder<List<Program>>(
        future: scheduleOf(widget.channel),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          // 오늘 하루 전체 (자정을 넘겨 이어지는 프로그램 포함)
          final today = DateTime(now.year, now.month, now.day);
          final list = snap.data!
              .where(
                (p) =>
                    p.end.isAfter(today) &&
                    p.start.isBefore(today.add(const Duration(days: 1))),
              )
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
            child: Column(
              children: [
                for (final p in list)
                  p == cur
                      ? _OnAirCard(
                          key: _curKey,
                          program: p,
                          channel: widget.channel,
                          now: now,
                        )
                      : _row(p, past: p.end.isBefore(now)),
              ],
            ),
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
      onTap: () =>
          openUrl(Platform.isAndroid ? p.homeMobile ?? mobileHome(home) : home),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: p.title, style: style),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                  Icons.open_in_new,
                  size: (style.fontSize ?? 15) - 2,
                  color: _text3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OnAirCard extends StatelessWidget {
  final Program program;
  final Channel channel;
  final DateTime now;
  const _OnAirCard({
    super.key,
    required this.program,
    required this.channel,
    required this.now,
  });

  @override
  Widget build(BuildContext context) => StreamBuilder<PlaybackState>(
    stream: handler.playbackState,
    builder: (context, snap) {
      final colors = _colorsOf(channel);
      final listening =
          channel == handler.current && (snap.data?.playing ?? false);
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: LinearGradient(
            colors: [
              colors[0].withValues(alpha: 0.45),
              colors[1].withValues(alpha: 0.15),
            ],
          ),
          border: Border.all(color: colors[1].withValues(alpha: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _onAirBadge(),
                const SizedBox(width: 8),
                Text(
                  '${_hm(program.start)} – ${_hm(program.end)}',
                  style: const TextStyle(color: _text2),
                ),
                const Spacer(),
              ],
            ),
            const SizedBox(height: 10),
            _TitleLink(
              program,
              const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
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
            Text(
              '${program.end.difference(now).inMinutes}분 남음',
              style: const TextStyle(color: _text3, fontSize: 12),
            ),
            if (!listening) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                ),
                onPressed: () => handler.playChannel(channel),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('지금 듣기'),
              ),
            ],
          ],
        ),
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
    final text =
        (old.existsSync() ? old.readAsStringSync() : '') +
        (logFile.existsSync() ? logFile.readAsStringSync() : '');
    final lines = text.split('\n').reversed.take(2000).join('\n');
    return Scaffold(
      appBar: AppBar(
        title: const Text('진단 로그'),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy_rounded),
            tooltip: '복사 (최근 2000줄)', // 전체(최대 4MB)는 Android 클립보드 한도(~1MB)를 넘는다
            onPressed: () => Clipboard.setData(ClipboardData(text: lines)),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SelectableText(
          lines,
          style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
        ),
      ),
    );
  }
}
