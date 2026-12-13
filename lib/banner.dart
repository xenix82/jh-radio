// 상단 도트 그림: 밤 창가의 라디오, 노트북, 커피, 펜던트 조명, 검정 고양이.
// 256×112 칸에 정수 사각형만 찍는다. 이미지 파일 없이 100ms마다 다시 그린다.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 그림의 높이/너비 비율.
const bannerAspect = 112 / 256;

/// 그림 바깥(상태 표시줄 뒤)에 칠할 벽 색.
const bannerWall = Color(0xFF0B0A15);

class NightBanner extends StatefulWidget {
  final bool playing;
  const NightBanner({super.key, required this.playing});

  @override
  State<NightBanner> createState() => _NightBannerState();
}

class _NightBannerState extends State<NightBanner> {
  final _frame = ValueNotifier(0);
  Timer? _timer;
  late final _life = AppLifecycleListener(onStateChange: _sync);

  // 화면에 안 보이면 그리지 않는다 (배터리)
  void _sync(AppLifecycleState? s) {
    final visible =
        s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    if (!visible) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _frame.value++);
    }
  }

  @override
  void initState() {
    super.initState();
    _life; // 구독 시작
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: BannerPainter(_frame, widget.playing),
        ),
      );
}

class BannerPainter extends CustomPainter {
  final ValueNotifier<int> frame;
  final bool playing;
  BannerPainter(this.frame, this.playing) : super(repaint: frame);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    // 높이에 맞추고 가운데에 둔다. 넓은 창에서는 벽과 책상이 양옆으로 이어진다
    final k = size.height / 112;
    canvas.translate((size.width - 256 * k) / 2, 0);
    canvas.scale(k);
    _Scene(canvas, frame.value, playing, (size.width / k / 2).ceil()).draw();
    canvas.restore();
  }

  @override
  bool shouldRepaint(BannerPainter old) => old.playing != playing;
}

/// 오늘의 달 위상 0..1 (0=삭, .5=보름). 기준 삭 2000-01-06 18:14 UTC, 삭망월 29.5306일.
double moonPhase(DateTime now) {
  final days =
      now.millisecondsSinceEpoch - DateTime.utc(2000, 1, 6, 18, 14).millisecondsSinceEpoch;
  final k = days / 86400000 / 29.530588853;
  return k - k.floorToDouble();
}

final _colors = <String, Color>{};

/// '#rgb', '#rrggbb', 'rgba(r,g,b,a)'
Color _color(String s) => _colors[s] ??= () {
      if (s.startsWith('#')) {
        final h = s.length == 4 ? s.substring(1).split('').map((c) => '$c$c').join() : s.substring(1);
        return Color(0xFF000000 | int.parse(h, radix: 16));
      }
      final p = s.substring(5, s.length - 1).split(',').map(double.parse).toList();
      return Color.fromRGBO(p[0].toInt(), p[1].toInt(), p[2].toInt(), p[3]);
    }();

int _round(num v) => (v + 0.5).floor();

double _ease(double k) => k <= 0 ? 0 : (k >= 1 ? 1 : k * k * (3 - 2 * k));

typedef _P = List<num>; // [x, y]
typedef _Part = void Function();

class _Scene {
  final Canvas canvas;
  final int f; // 프레임 (100ms)
  final int t;
  final bool on;
  final int half; // 화면 절반 너비(그림 칸 단위): 벽/책상을 여기까지 늘린다
  final _paint = Paint()..isAntiAlias = false;
  double _alpha = 1;
  int _ox = 0, _oy = 0; // 달빛 테두리용 어긋남
  double? _starX; // 별똥별이 떨어지는 동안의 위치
  int _eyeUp = 0;

  _Scene(this.canvas, this.f, this.on, this.half) : t = (f * 0.625).floor();

  // ── 기본 도형
  void r(num x, num y, num w, num h, String c) {
    final col = _color(c);
    _paint.color = _alpha == 1 ? col : col.withValues(alpha: col.a * _alpha);
    canvas.drawRect(
        Rect.fromLTWH((x.toInt() + _ox).toDouble(), (y.toInt() + _oy).toDouble(),
            w.toInt().toDouble(), h.toInt().toDouble()),
        _paint);
  }

  void poly(List<_P> p, String c) {
    final ys = p.map((q) => q[1]);
    final top = ys.reduce(math.min), bottom = ys.reduce(math.max);
    for (var y = top.toInt(); y < bottom; y++) {
      final xs = <double>[];
      for (var i = 0; i < p.length; i++) {
        final a = p[i], b = p[(i + 1) % p.length];
        if ((a[1] <= y + .5) != (b[1] <= y + .5)) {
          xs.add(a[0] + (y + .5 - a[1]) * (b[0] - a[0]) / (b[1] - a[1]));
        }
      }
      xs.sort();
      for (var i = 0; i + 1 < xs.length; i += 2) {
        r(_round(xs[i]), y, _round(xs[i + 1]) - _round(xs[i]), 1, c);
      }
    }
  }

  void el(int cx, int cy, int rx, int ry, String c) {
    for (var y = -ry; y <= ry; y++) {
      final w = _round(rx * math.sqrt(1 - (y * y) / ((ry + .5) * (ry + .5))));
      r(cx - w, cy + y, w * 2 + 1, 1, c);
    }
  }

  void ln(num x1, num y1, num x2, num y2, String c, [int w = 1]) {
    final m = math.max((x2 - x1).abs(), (y2 - y1).abs());
    final n = m == 0 ? 1 : m;
    for (var i = 0; i <= n; i++) {
      r(_round(x1 + (x2 - x1) * i / n), _round(y1 + (y2 - y1) * i / n), w, w, c);
    }
  }

  void box(int x, int y, int w, int h, String c, [String o = '#120b14']) {
    r(x + 1, y - 1, w - 2, h + 2, o);
    r(x - 1, y + 1, w + 2, h - 2, o);
    r(x, y, w, h, o);
    r(x + 1, y, w - 2, h, c);
    r(x, y + 1, w, h - 2, c);
  }

  String dm(String a, String b) => on ? a : b;

  void draw() {
    final left = 128 - half - 1, full = half * 2 + 2;
    // ── 벽
    const wall = ['#0b0a15', '#0d0c19', '#100e1d', '#121020'];
    for (var i = 0; i < 4; i++) {
      r(left, i * 22, full, 24, wall[i]);
    }
    _window();
    _curtains();

    // ── 책상
    r(left, 87, full, 1, dm('#6d4a50', '#3a2e3f'));
    r(left, 88, full, 5, dm('#4a3038', '#271f2e'));
    r(left, 93, full, 19, dm('#2c1d26', '#181320'));
    r(left, 93, full, 1, '#0b0810');
    if (on) el(236, 89, 24, 2, 'rgba(235,175,100,0.18)');

    _radio();
    _notes();
    _Cat(this).draw();
    _laptop();
    _coffee();
    _lamp();

    // 전체를 한 번 눌러 차분하게
    r(left, 0, full, 112, on ? 'rgba(30,16,50,0.06)' : 'rgba(8,8,28,0.22)');
  }

  void _window() {
    r(37, 23, 182, 63, '#1d1a30');
    const sky = ['#121230', '#181639', '#211b43', '#2c214d', '#3a2955', '#4a315b'];
    for (var i = 0; i < sky.length; i++) {
      r(40, 26 + i * 9, 176, 9, sky[i]);
      if (i > 0) {
        for (var x = 40; x < 216; x += 2) {
          r(x + (i % 2), 26 + i * 9, 1, 1, sky[i - 1]);
        }
      }
    }
    // 구름: 아주 천천히 흐르고, 창 밖으로 나가면 반대편에서 다시 들어온다
    const clouds = [
      [52, 52, 34, 1.0], [64, 55, 18, 1.0], [128, 46, 44, .7], [150, 43, 20, .7], [196, 60, 30, .85],
    ];
    for (final cl in clouds) {
      final x = cl[0] as int, y = cl[1] as int, w = cl[2] as int, v = cl[3] as double;
      final cx = 40 + ((x - 40 + (f * 0.09 * v).floor()) % 220) - 30;
      void band(int bx, int by, int bw, String a) {
        final l = math.max(40, bx), rr = math.min(216, bx + bw);
        if (rr > l) r(l, by, rr - l, 1, 'rgba(160,122,172,$a)');
      }

      band(cx + 6, y - 1, w - 16, '0.12');
      band(cx, y, w, '0.24');
      band(cx + 4, y + 1, w - 9, '0.15');
    }
    _moon();
    const stars = [[50, 32], [72, 29], [96, 37], [118, 30], [154, 33], [206, 31], [108, 48], [200, 50]];
    for (var i = 0; i < stars.length; i++) {
      if ((t + i * 9) % 31 > 4) r(stars[i][0], stars[i][1], 1, 1, '#9d98bd');
    }
    _shootingStar();
    // 도시
    for (final b in const [
      [40, 66, 16], [58, 62, 10], [76, 70, 18], [100, 64, 9], [118, 68, 22],
      [148, 60, 11], [166, 69, 17], [190, 63, 12], [206, 68, 10],
    ]) {
      r(b[0], b[1], b[2], 83 - b[1], '#1c1735');
    }
    const near = [
      [40, 73, 22], [60, 70, 14], [84, 76, 20], [110, 73, 13],
      [130, 77, 24], [158, 72, 16], [180, 75, 20], [202, 73, 14],
    ];
    for (var b = 0; b < near.length; b++) {
      final x = near[b][0], y = near[b][1], w = near[b][2];
      r(x, y, w, 83 - y, '#0d0b1c');
      for (var yy = y + 3; yy < 82; yy += 3) {
        for (var xx = x + 2; xx < x + w - 1; xx += 3) {
          if ((xx * 7 + yy * 13 + b) % 9 < 2 && (t + xx * 5 + yy) % 140 >= 14) {
            r(xx, yy, 1, 1, (xx + yy) % 3 != 0 ? '#a8794a' : '#6f7fb0');
          }
        }
      }
    }
    const lights = [
      [62, 65], [80, 74], [104, 67], [115, 77], [125, 71],
      [152, 63], [153, 69], [170, 75], [195, 67], [209, 76],
    ];
    for (var i = 0; i < lights.length; i++) {
      if ((f + i * 230) % 900 < 120) continue; // 가끔 한 집씩 불이 꺼진다
      final x = lights[i][0], y = lights[i][1];
      r(x, y, 2, 2, dm('rgba(232,218,172,0.78)', 'rgba(208,198,168,0.55)'));
      r(x - 1, y - 1, 4, 4, 'rgba(232,218,172,0.08)');
    }
    r(96, 26, 2, 57, '#1d1a30');
    r(158, 26, 2, 57, '#1d1a30');
    r(37, 83, 182, 3, '#2a2540');
  }

  /// 오늘 날짜의 실제 위상. 북반구: 차오를 땐 오른쪽이 밝다.
  void _moon() {
    final p = moonPhase(DateTime.now());
    const radius = 7, mx = 184, my = 39;
    final cos = math.cos(p * 2 * math.pi);
    final lit = (1 - cos) / 2;
    el(mx, my, radius + 3, radius + 3, 'rgba(220,205,235,${(0.02 + 0.06 * lit).toStringAsFixed(3)})');
    el(mx, my, radius, radius, '#2b2650');
    for (var y = -radius; y <= radius; y++) {
      final w = _round(radius * math.sqrt(1 - (y * y) / ((radius + .5) * (radius + .5))));
      final tx = w * cos;
      for (var x = -w; x <= w; x++) {
        if (!(p < .5 ? x >= tx : x <= -tx)) continue;
        final crater = (x + 2) * (x + 2) + (y + 2) * (y + 2) < 4 ||
            (x - 3) * (x - 3) + (y - 1) * (y - 1) < 2 ||
            (x == -1 && y == 4);
        r(mx + x, my + y, 1, 1, crater ? '#a89fc0' : '#cfc6de');
      }
    }
  }

  /// 가끔(약 70초) 천천히 3.6초에 걸쳐 떨어진다.
  void _shootingStar() {
    final q = f % 700 - 420;
    if (q < 0 || q >= 36) return;
    final k = q / 36, x = 196 - k * 110, y = 29 + k * 30;
    final a = math.min(1.0, math.min(q / 6, (36 - q) / 10));
    _starX = x;
    for (var i = 0; i < 18; i++) {
      final px = _round(x + i), py = _round(y - i * 0.27);
      if (px >= 40 && px < 216 && py >= 26) {
        r(px, py, 1, 1, 'rgba(220,215,255,${(a * 0.75 * (1 - i / 18)).toStringAsFixed(2)})');
      }
    }
    if (x >= 40) {
      _alpha = a;
      r(_round(x), _round(y), 2, 1, '#fff');
      r(_round(x), _round(y) - 1, 1, 3, 'rgba(255,255,255,0.5)');
      _alpha = 1;
    }
  }

  /// 위는 넓게, 끈으로 묶고, 아래는 다시 퍼지는 커튼 (좌우 대칭).
  void _curtains() {
    final c0 = dm('#4f2f4e', '#30203c'), c1 = dm('#64405f', '#3b2948'), c2 = dm('#37203a', '#22162d');
    final sw = _round(math.sin(t / 16));
    for (final d in const [1, -1]) {
      int mx(int v) => d == 1 ? v : 256 - v;
      List<_P> mirror(List<_P> pts) => [for (final p in pts) [mx(p[0] as int), p[1]]];
      poly(mirror([[24, 23], [58, 23], [52, 40], [42, 52], [35, 60], [24, 60]]), c0);
      poly(mirror([[24, 63], [35, 63], [41, 72], [45 + sw, 87], [24, 87]]), c0);
      void fold(List<List<int>> pts, String col) {
        for (var i = 0; i < pts.length - 1; i++) {
          ln(mx(pts[i][0]), pts[i][1], mx(pts[i + 1][0]), pts[i + 1][1], col);
        }
      }

      fold([[30, 22], [29, 45], [28, 59]], c2);
      fold([[39, 22], [36, 42], [31, 59]], c2);
      fold([[49, 22], [44, 44], [34, 59]], c2);
      fold([[34, 22], [32, 44], [29, 59]], c1);
      fold([[44, 22], [40, 44], [32, 59]], c1);
      fold([[28, 64], [29, 86]], c2);
      fold([[32, 64], [36 + sw, 86]], c2);
      fold([[34, 64], [41 + sw, 86]], c1);
      fold([[30, 64], [32, 86]], c1);
      r(mx(d == 1 ? 24 : 37), 60, 13, 3, dm('#7d5a72', '#4b3756'));
      r(mx(d == 1 ? 24 : 37), 62, 13, 1, c2);
    }
    r(22, 22, 212, 2, '#3d3040');
  }

  void _radio() {
    final rc = on ? ['#6b4c46', '#7f5d55', '#4b3432'] : ['#43313a', '#503b43', '#2f222b'];
    ln(61, 75, 69, 61, '#5d5a72');
    r(69, 60, 2, 2, '#8d8aa4');
    box(41, 75, 25, 12, rc[0], '#0b0810');
    r(43, 76, 21, 1, rc[1]);
    r(43, 85, 21, 1, rc[2]);
    el(47, 81, 4, 4, '#0b0810');
    el(47, 81, 3, 3, '#1d1220');
    for (var y = 79; y <= 83; y += 2) {
      for (var x = 45; x <= 49; x += 2) {
        r(x, y, 1, 1, dm('#8a7066', '#57424a'));
      }
    }
    box(54, 78, 10, 4, dm('#cfae82', '#2d2430'), '#0b0810');
    for (var x = 56; x < 64; x += 3) {
      r(x, 79, 1, 1, dm('#6e5644', '#4a3c46'));
    }
    r(on ? 59 + _round(math.sin(t / 11) * 2) : 58, 78, 1, 4, dm('#96524c', '#563640'));
    for (final x in const [55, 61]) {
      r(x, 84, 2, 1, '#0b0810');
      r(x, 83, 1, 1, '#a3968c');
    }
    r(58, 83, 1, 1, dm('#9fbfa0', '#2e2830'));
  }

  void _notes() {
    if (!on) return;
    const cols = ['#8fb4d9', '#c99ac0', '#d6c48e'];
    for (var i = 0; i < 3; i++) {
      final c = cols[i];
      final p = (t + i * 13) % 40;
      final x = 38 + i * 11 + _round(math.sin((p + i * 5) / 5) * 3), y = 60 - _round(p * 0.6);
      _alpha = math.max(0.0, math.min(0.8, math.min(p / 6, (40 - p) / 14)));
      el(x, y + 7, 2, 1, c);
      r(x + 2, y, 1, 7, c);
      ln(x + 2, y, x + 5, y + 3, c);
      _alpha = 1;
    }
  }

  /// 화면이 보이게 열어 둔 노트북.
  void _laptop() {
    el(191, 88, 20, 1, 'rgba(0,0,0,0.4)');
    box(177, 66, 28, 18, dm('#55566a', '#3a3b4c'), '#0b0810');
    r(179, 68, 24, 14, dm('#2a2f52', '#151728'));
    if (on) {
      r(182, 71, 8, 8, '#4a4470');
      el(186, 75, 2, 2, '#8f86b4');
      r(193, 72, 8, 1, '#a9a4c4');
      r(193, 75, 6, 1, '#6f6a90');
      r(193, 78, 7, 1, '#6f6a90');
      r(175, 62, 32, 26, 'rgba(150,165,230,0.035)');
    } else {
      r(189, 74, 4, 2, '#3a3d5c');
    }
    poly([[175, 84], [207, 84], [211, 88], [171, 88]], '#0b0810');
    poly([[176, 84], [206, 84], [209, 87], [173, 87]], dm('#6c6d82', '#484a5c'));
    for (var x = 180; x < 204; x += 3) {
      r(x, 85, 2, 1, dm('#4a4b5e', '#333444'));
    }
  }

  void _coffee() {
    el(223, 87, 8, 1, '#1a1420');
    el(229, 80, 3, 3, '#0b0810');
    el(229, 80, 2, 2, dm('#a99c94', '#6a6068'));
    el(228, 80, 1, 1, '#0b0810');
    box(218, 77, 11, 10, dm('#a99c94', '#6a6068'));
    r(219, 78, 2, 8, dm('#beb2a8', '#7b7078'));
    r(219, 77, 9, 1, '#33242f');
    for (var k = 0; k < 3; k++) {
      for (var i = 0; i < 30; i++) {
        final wave = math.sin(i / 4.2 - f / 7 + k * 2.1) * (1 + i / 8);
        final x = 220 + k * 3 + _round(wave), y = 75 - i;
        final a = 0.34 * (1 - i / 30) * (0.65 + 0.35 * math.sin(i / 3 - f / 5 + k));
        if (a > 0.02) {
          r(x, y, i > 10 && i < 24 ? 2 : 1, 1,
              'rgba(230,222,242,${(i > 10 ? a * 0.7 : a).toStringAsFixed(2)})');
        }
      }
    }
  }

  /// 작은 삼각 유리갓 펜던트. 재생 중에만 켜진다.
  void _lamp() {
    const x = 236;
    if (on) {
      el(x, 41, 13, 11, 'rgba(250,212,150,0.05)');
      el(x, 41, 9, 7, 'rgba(250,212,150,0.08)');
      el(x, 41, 5, 4, 'rgba(250,212,150,0.12)');
      poly([[x - 5, 43], [x + 6, 43], [x + 28, 88], [x - 27, 88]], 'rgba(250,208,145,0.11)');
      poly([[x - 4, 43], [x + 5, 43], [x + 18, 88], [x - 17, 88]], 'rgba(255,220,160,0.12)');
      el(x, 89, 26, 3, 'rgba(245,200,130,0.20)');
      el(x, 88, 16, 2, 'rgba(255,218,160,0.26)');
    }
    ln(x, 0, x, 32, '#2f2a40');
    r(x - 1, 32, 3, 3, '#b8976a');
    for (var i = 0; i < 8; i++) {
      final w = _round(i * 6 / 7);
      r(x - w, 35 + i, w * 2 + 1, 1, dm('rgba(255,214,160,0.45)', 'rgba(150,160,200,0.22)'));
      for (final d in [-w, w]) {
        r(x + d, 35 + i, 1, 1, dm('#ecd8ba', '#6d7092'));
      }
    }
    r(x - 6, 43, 13, 1, dm('#d2ad78', '#5d5a70'));
    if (on) {
      r(x - 1, 39, 3, 4, '#fff0c4');
      r(x, 40, 1, 2, '#ffffff');
      r(x - 2, 44, 5, 1, 'rgba(255,240,205,0.7)');
    } else {
      r(x, 39, 1, 3, '#4d4a60');
    }
  }
}

/// 검정 고양이. 좌표는 원래 크기로 쓰고 (130, 87)을 기준으로 82%로 줄여 찍는다. 눈만 그대로.
class _Cat {
  final _Scene s;
  _Cat(this.s);

  static const _k = 0.82;
  static const _fur = '#0d0a17', _fur2 = '#1f1b36', _sep = '#2b2540', _dark = '#0b0810';
  static const _eye = '#d8b45a', _glint = '#fbe9ae', _glow = '225,185,90'; // 금빛 눈
  String fur = _fur;

  int get f => s.f;
  int _sx(num x) => _round(130 + (x - 130) * _k);
  int _sy(num y) => _round(87 + (y - 87) * _k);
  int _sz(num v) => math.max(1, _round(v * _k));

  void r(num x, num y, num w, num h, String c) => s.r(_sx(x), _sy(y),
      math.max(1, _sx(x + w) - _sx(x)), math.max(1, _sy(y + h) - _sy(y)), c);
  void el(int cx, int cy, int rx, int ry, String c) =>
      s.el(_sx(cx), _sy(cy), _sz(rx), _sz(ry), c);
  void ln(num x1, num y1, num x2, num y2, String c, [int w = 1]) =>
      s.ln(_sx(x1), _sy(y1), _sx(x2), _sy(y2), c, _sz(w));
  void poly(List<_P> p, String c) =>
      s.poly([for (final q in p) [_sx(q[0]), _sy(q[1])]], c);

  // 덩어리: 색(fur)은 칠할 때 읽는다
  _Part _oval(int cx, int cy, int rx, int ry) => () => el(cx, cy, rx, ry, fur);
  _Part _shape(List<_P> p) => () => poly(p, fur);
  _Part _rect(num x, num y, num w, num h) => () => r(x, y, w, h, fur);
  _Part _tail(List<List<int>> p) => () {
        for (var i = 0; i < p.length - 1; i++) {
          ln(p[i][0], p[i][1], p[i + 1][0], p[i + 1][1], fur, 3);
        }
      };

  /// 달빛 색으로 1칸 어긋나게 먼저 칠하고 털색으로 덮어 테두리를 만든다.
  void paint(List<_Part> parts) {
    fur = s.dm('#6d7fc0', '#4a5a98');
    s._ox = 1;
    s._oy = -1;
    for (final p in parts) {
      p();
    }
    s._ox = 0;
    s._oy = 0;
    fur = _fur;
    for (final p in parts) {
      p();
    }
  }

  List<List<int>> _curve(int x0, int y0, int x1, int y1, int x2, int y2) => List.generate(9, (i) {
        final k = i / 8;
        return [
          _round((1 - k) * (1 - k) * x0 + 2 * (1 - k) * k * x1 + k * k * x2),
          _round((1 - k) * (1 - k) * y0 + 2 * (1 - k) * k * y1 + k * k * y2),
        ];
      });

  List<_Part> _ears(int x, int y) => [
        for (final d in const [-1, 1])
          _shape([[x + d * 10, y - 2], [x + d * 9, y - 13], [x + d * 2, y - 7]]),
      ];

  void _inner(int x, int y) {
    for (final d in const [-1, 1]) {
      poly([[x + d * 8, y - 5], [x + d * 8, y - 10], [x + d * 4, y - 7]], '#4a3248');
    }
  }

  bool get _blink => f % 67 < 3 || f % 211 < 14;

  /// 눈은 축소하지 않는다 (줄이면 동공이 눈을 둘로 갈라 보인다).
  void _eyes(int x, int y, String mode, int look) {
    final ey = _sy(y);
    for (final d in const [-4, 4]) {
      final ex = _sx(x) + d;
      if (mode == 'closed') {
        s.r(ex - 2, ey, 1, 1, '#6a6088');
        s.r(ex - 1, ey + 1, 3, 1, '#6a6088');
        s.r(ex + 2, ey, 1, 1, '#6a6088');
      } else if (mode == 'half') {
        s.r(ex - 2, ey, 5, 2, _eye);
        s.r(ex + look, ey, 1, 2, _dark);
        s.r(ex - 2, ey - 1, 5, 1, _fur);
      } else {
        s.r(ex - 3, ey - 2, 7, 5, 'rgba($_glow,0.12)');
        s.r(ex - 2, ey - 3, 5, 7, 'rgba($_glow,0.08)');
        s.r(ex - 1, ey - 2, 3, 1, _eye);
        s.r(ex - 2, ey - 1, 5, 3, _eye);
        s.r(ex - 1, ey + 2, 3, 1, _eye);
        s.r(ex + look, ey - 1 - s._eyeUp, 1, 3, _dark);
        s.r(ex - 1, ey - 1, 1, 1, _glint);
      }
    }
  }

  void _face(int x, int y, String mode, [int look = 0]) {
    _eyes(x + look, y, mode, look.sign);
    r(x - 1 + look, y + 3, 2, 1, '#7d5866');
    for (final d in const [-1, 1]) {
      ln(x + d * 5 + look, y + 3, x + d * 13 + look, y + 2, 'rgba(200,190,230,0.45)');
      ln(x + d * 5 + look, y + 5, x + d * 12 + look, y + 6, 'rgba(200,190,230,0.3)');
    }
  }

  void _tailTip(List<List<int>> p) => el(p.last[0] + 1, p.last[1] + 1, 1, 1, _fur2);

  /// 앉기: 숨쉬기, 꼬리 살랑, 귀 쫑긋, 둘러보기. 별똥별은 고개를 들고 따라간다.
  void _sit(int cx, [int? glance]) {
    final br = math.sin(f / 7) > 0.3 ? 1 : 0;
    final star = s._starX;
    final watch = star != null;
    final look = watch
        ? _round((star - 134) / 16).clamp(-3, 3)
        : glance ?? (f % 160 > 118 ? (f % 320 > 160 ? 2 : -2) : 0);
    final hx = cx + (watch ? look : _round(look / 2)), hy = 64 - br - (watch ? 2 : 0);
    final sw = math.sin(f / 11);
    final tail = _curve(cx + 8, 84, cx + 23, 89, cx + 18 + _round(sw * 5), 70 + _round(sw.abs() * 3));
    final twitch = f % 97 < 4;
    paint([
      _tail(tail),
      _oval(cx, 80, 10, 7),
      _oval(cx - 7, 83, 4, 4),
      _oval(cx + 7, 83, 4, 4),
      _oval(cx, 74 - br, 7, 8),
      _rect(cx - 5, 76, 4, 11),
      _rect(cx + 1, 76, 4, 11),
      _oval(hx, hy, 10, 8),
      for (final d in const [-1, 1])
        _shape([
          [hx + d * 10, hy - 2],
          [hx + d * 9 + (twitch && d > 0 ? 2 : 0), hy - 13],
          [hx + d * 2, hy - 7],
        ]),
    ]);
    _tailTip(tail);
    ln(cx, 79, cx, 86, _fur2);
    for (final x in [cx - 5, cx + 1]) {
      r(x + 1, 86, 1, 1, '#3a3350');
      r(x + 3, 86, 1, 1, '#3a3350');
    }
    _inner(hx, hy);
    if (watch) {
      s._eyeUp = 1;
      _face(hx, hy, 'open', look.sign);
      s._eyeUp = 0;
    } else {
      _face(hx, hy, _blink ? 'closed' : 'open', look);
    }
  }

  /// 달 보기: 등을 돌리고 앉아 창밖 달을 올려다본다. 중간에 어깨너머로 돌아본다.
  void _gaze(int cx, int q) {
    final br = math.sin(f / 9) > 0.3 ? 1 : 0;
    final back = q > 58 && q < 78;
    final hx = cx + (back ? -1 : 2), hy = 63 - br - (back ? 0 : 1);
    final sw = _round(math.sin(f / 12) * 4);
    final tail = _curve(cx - 3, 85, cx - 22, 88, cx - 21 + sw, 76);
    paint([_oval(cx, 80, 11, 7), _oval(cx, 73 - br, 7, 9), _oval(hx, hy, 10, 8), ..._ears(hx, hy)]);
    paint([_tail(tail)]);
    _tailTip(tail);
    ln(cx, 73, cx, 80, _fur2); // 등줄기
    if (back) _face(hx - 1, hy + 1, q < 62 || q > 74 ? 'half' : 'open', -2);
  }

  /// 옆모습 걷기. [dir] -1=왼쪽, [ph] 걸음 위상.
  void _walk(int cx, int dir, double ph) {
    final y = 76 + (math.cos(ph * 2) > 0.4 ? 1 : 0);
    final hx = cx + dir * 13, hy = y - 7;
    _Part leg(int dx, double off, bool near) {
      final fx = cx + dx + _round(math.sin(ph + off) * 4 * dir);
      final fy = 86 - math.max(0, _round(math.cos(ph + off) * 3));
      return () {
        final c = near ? fur : _fur2;
        ln(cx + dx - 1, y + 2, fx - 1, fy - 2, c, 3);
        r(fx - 1 + (dir > 0 ? 0 : -1), fy - 1, 4, 2, c);
      };
    }

    final sway = _round(math.sin(f / 6) * 3);
    final tail = _curve(cx - dir * 11, y - 2, cx - dir * 24, y - 6, cx - dir * 19 + sway, y - 19);
    paint([leg(-7 * dir, math.pi, false), leg(8 * dir, 0, false)]);
    paint([
      _tail(tail),
      _oval(cx - dir * 6, y, 8, 7),
      _oval(cx + dir, y, 10, 6),
      _oval(cx + dir * 7, y, 7, 6),
      leg(-10 * dir, 0, true),
      leg(10 * dir, math.pi, true),
      _oval(hx, hy, 9, 7),
      ..._ears(hx, hy),
    ]);
    _tailTip(tail);
    _inner(hx, hy);
    _face(hx + dir, hy, _blink ? 'closed' : 'open');
  }

  // 기지개 키프레임. 순서: 몸통 8점, 머리, 앞어깨, 앞발, 뒷허벅지, 뒷발, 꼬리 3점 (오른쪽을 보는 기준)
  static const _stand = [
    [8, 68], [-1, 69], [-11, 68], [-17, 73], [-15, 81], [-6, 80], [3, 81], [12, 77],
    [15, 66], [8, 75], [9, 85], [-12, 75], [-12, 85], [-15, 72], [-27, 68], [-22, 55],
  ];
  static const _bow = [
    [10, 76], [1, 70], [-9, 62], [-16, 65], [-15, 75], [-6, 75], [3, 81], [13, 84],
    [18, 75], [10, 81], [27, 85], [-11, 70], [-13, 85], [-14, 65], [-27, 52], [-14, 44],
  ];
  static const _arch = [
    [9, 67], [-2, 59], [-11, 63], [-16, 71], [-14, 80], [-7, 73], [2, 72], [11, 76],
    [15, 70], [8, 73], [9, 85], [-11, 72], [-10, 85], [-15, 68], [-24, 48], [-17, 39],
  ];

  /// 기지개: 서기 → 앞발 쭉(엉덩이 들기) → 등 둥글게 → 서기.
  void _stretch(int cx, int q) {
    final (a, b, k) = q < 16
        ? (_stand, _bow, q / 16)
        : q < 34
            ? (_bow, _bow, 0.0)
            : q < 46
                ? (_bow, _arch, (q - 34) / 12)
                : q < 58
                    ? (_arch, _arch, 0.0)
                    : (_arch, _stand, (q - 58) / 12);
    final e = _ease(k);
    final p = [
      for (var i = 0; i < a.length; i++)
        [cx - _round(a[i][0] + (b[i][0] - a[i][0]) * e), _round(a[i][1] + (b[i][1] - a[i][1]) * e)],
    ];
    final hx = p[8][0], hy = p[8][1];
    final shiver = q > 18 && q < 32 && f % 4 < 2 ? 1 : 0;
    _Part limb(List<int> from, List<int> to, int w, {bool far = false}) => () {
          final c = far ? _fur2 : fur;
          final dx = far ? -4 : 0, dy = far ? -1 : 0;
          ln(from[0] + dx - 1, from[1] + dy, to[0] + dx - 1, to[1] + dy - 1, c, w);
          r(to[0] + dx - 3, to[1] + dy, 5, 2, c);
        };
    paint([limb(p[9], p[10], 3, far: true), limb(p[11], p[12], 4, far: true)]);
    final tail =
        _curve(p[13][0], p[13][1] + shiver, p[14][0], p[14][1], p[15][0] + shiver, p[15][1]);
    paint([
      _tail(tail),
      _shape(p.sublist(0, 8)),
      _oval(p[11][0], p[11][1], 6, 6),
      _oval(p[9][0] + 1, p[9][1] - 3, 5, 5),
      limb(p[9], p[10], 4),
      limb(p[11], p[12], 4),
      _oval(hx, hy, 9, 7),
      ..._ears(hx, hy),
    ]);
    _tailTip(tail);
    _inner(hx, hy);
    ln(p[9][0], p[9][1] + 1, p[10][0], p[10][1] - 2, _fur2);
    _face(hx - 1, hy, q > 12 && q < 56 ? 'closed' : 'open');
  }

  /// 식빵 자세.
  void _loaf(int cx) {
    final br = math.sin(f / 12) > 0 ? 1 : 0;
    final hx = cx - 8;
    const hy = 71;
    paint([
      _oval(cx + 2, 79 - br, 16, 7 + br),
      _rect(cx - 14, 79, 32, 8),
      _oval(hx, hy, 10, 8),
      ..._ears(hx, hy),
    ]);
    _inner(hx, hy);
    _face(hx, hy, f % 110 < 76 ? 'closed' : (f % 110 < 84 ? 'half' : 'open'));
    final tip = f % 90 < 8 ? 2 : 0;
    ln(cx + 16, 84, cx - 4, 85 - tip, _sep, 4);
    ln(cx + 16, 85, cx - 3, 86 - tip, _fur, 3);
  }

  /// 웅크려 자기.
  void _sleep(int cx) {
    final br = math.sin(f / 11) > 0 ? 1 : 0;
    final hx = cx - 9;
    const hy = 79;
    paint([
      _oval(cx + 3, 80 - br, 17, 6 + br),
      _rect(cx - 10, 81, 28, 6),
      _oval(hx, hy, 10, 7),
      ..._ears(hx, hy),
    ]);
    _inner(hx, hy);
    _face(hx, hy, 'closed');
    ln(cx + 19, 83, cx - 6, 85, _sep, 4);
    ln(cx + 19, 84, cx - 5, 86, _fur, 3);
    for (var k = 0; k < 3; k++) {
      final p = (f ~/ 2 + k * 10) % 30;
      final n = 2 + p ~/ 10, x = cx + 2 + _round(p * 0.6), y = 64 - _round(p * 0.8);
      s._alpha = math.max(0.0, math.min(0.7, math.min(p / 5, (30 - p) / 10)));
      r(x, y, n + 2, 1, '#9c98c0');
      ln(x + n + 1, y, x, y + n + 1, '#9c98c0');
      r(x, y + n + 1, n + 2, 1, '#9c98c0');
      s._alpha = 1;
    }
  }

  void draw() {
    const home = 130, leftSpot = 102;
    if (!s.on) {
      // 정지: 식빵과 잠을 18초마다 번갈아
      (f ~/ 180).isOdd ? _sleep(122) : _loaf(122);
      return;
    }
    // 약 52초 주기: 대부분 앉아 있고 가끔 달 보기·기지개·산책
    final k = f % 520;
    if (k >= 80 && k < 180) {
      _gaze(home, k - 80);
    } else if (k >= 260 && k < 330) {
      _stretch(home, k - 260);
    } else if (k >= 370 && k < 506) {
      // 왼쪽으로 걸어가 앉아 둘러보고 돌아온다
      final q = k - 370;
      const n = 44, pause = 48;
      int go(double v) => _round(home - (home - leftSpot) * v);
      if (q < n) {
        _walk(go(_ease(q / n) * .5 + q / n * .5), -1, q * 0.55);
      } else if (q < n + pause) {
        _sit(leftSpot, q < n + 14 ? -2 : (q < n + 30 ? 2 : 0));
      } else {
        _walk(go(1 - (q - n - pause) / n), 1, q * 0.55);
      }
    } else {
      _sit(home);
    }
  }
}
