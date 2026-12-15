import 'dart:convert';
import 'dart:io' show HttpClient, SecurityContext;

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'cbs_root.dart';
import 'channel.dart';

class Program {
  final String title, host;
  final String? image; // 프로그램 공식 이미지 (https)
  final String? home; // 프로그램 홈페이지 (https). 없으면 null
  final String? homeMobile; // 모바일 전용 주소가 따로 있을 때
  final DateTime start, end;
  const Program(this.title, this.start, this.end, {this.host = '', this.image, this.home, this.homeMobile});
}

/// 홈페이지 주소: http(s)만, 아니면 null.
String? _home(Object? u) {
  final s = (u as String?)?.trim() ?? '';
  return RegExp(r'^https?://', caseSensitive: false).hasMatch(s)
      ? s.replaceFirst(RegExp(r'^http:', caseSensitive: false), 'https:')
      : null;
}

/// 모바일용 주소. KBS/SBS는 따로 있고, MBC는 반응형이라 그대로.
String mobileHome(String u) {
  final k = RegExp(r'^(https://program\.kbs\.co\.kr/[^?#]*?)/?$').firstMatch(u);
  if (k != null) return '${k[1]}/mobile/index.html';
  return u.replaceFirst('//programs.sbs.co.kr/', '//m.programs.sbs.co.kr/');
}

/// 빈 값은 null, http는 https로 (Android는 http 이미지를 막는다).
String? _img(Object? u) {
  final s = (u as String?)?.trim() ?? '';
  return s.isEmpty ? null : s.replaceFirst(RegExp(r'^http:'), 'https:');
}

/// now 이후 가장 먼저 시작하는 프로그램.
Program? nextProgram(List<Program> list, DateTime now) {
  Program? best;
  for (final p in list) {
    if (p.start.isAfter(now) && (best == null || p.start.isBefore(best.start))) best = p;
  }
  return best;
}

/// 진행자: API 값이 없으면 제목에서 추정 ('배철수의 음악캠프', '두시의 데이트 안영미입니다').
String hostOf(String title, String? field) {
  if (field != null && field.trim().isNotEmpty) return field.trim();
  final t = title.trim();
  final a = RegExp(r'(\S+)입니다$').firstMatch(t);
  if (a != null) return a[1]!;
  final b = RegExp(r'^([가-힣]{2,4})의 ').firstMatch(t)?[1];
  // ponytail: '정오의 희망곡' 같은 시간대 제목은 목록으로 거른다. 틀리면 여기에 추가.
  const notNames = {'정오', '두시', '세시', '네시', '아침', '저녁', '오늘', '새벽', '한밤', '오후', '오전', '주말', '세상', '음악'};
  return b == null || notNames.contains(b) ? '' : b;
}

/// KBS처럼 한 프로그램이 30분 단위로 쪼개져 오면 하나로 합친다.
List<Program> mergeParts(List<Program> l) {
  final out = <Program>[];
  for (final p in l) {
    final last = out.isEmpty ? null : out.last;
    if (last != null && last.title == p.title && last.end == p.start) {
      out[out.length - 1] = Program(last.title, last.start, p.end, host: last.host, image: last.image, home: last.home, homeMobile: last.homeMobile);
    } else {
      out.add(p);
    }
  }
  return out;
}

Program? currentProgram(List<Program> list, DateTime now) {
  for (final p in list) {
    if (!now.isBefore(p.start) && now.isBefore(p.end)) return p;
  }
  return null;
}

/// 'yyyyMMdd' 또는 'yyyy-MM-dd' + 시/분. 24시 이상(다음 날 새벽)도 허용.
DateTime _at(String date, int h, int m) {
  final d = date.replaceAll('-', '');
  return DateTime(int.parse(d.substring(0, 4)), int.parse(d.substring(4, 6)),
          int.parse(d.substring(6, 8)))
      .add(Duration(hours: h, minutes: m));
}

/// 종료가 시작보다 앞서면 자정을 넘긴 것.
Program _prog(String title, DateTime s, DateTime e, [String? host, Object? image, Object? home, String? homeMobile]) =>
    Program(title, s, e.isAfter(s) ? e : e.add(const Duration(days: 1)),
        host: hostOf(title, host), image: _img(image), home: _home(home), homeMobile: homeMobile);

int _i(String s, int a, int b) => int.parse(s.substring(a, b));

/// KBS weekly API: [{schedules:[{service_date, service_start_time:'HHmmss00', ...}]}]
List<Program> parseKbs(String body) => [
      for (final day in jsonDecode(body) as List)
        for (final x in day['schedules'] as List)
          _prog(
            x['program_title'] as String,
            _at(x['service_date'], _i(x['service_start_time'], 0, 2),
                _i(x['service_start_time'], 2, 4)),
            _at(x['service_date'], _i(x['service_end_time'], 0, 2),
                _i(x['service_end_time'], 2, 4)),
            x['program_actor'] as String?,
            x['image_w'],
            x['homepage_url'],
          ),
    ];

/// MBC: [{Title, BroadDate:'yyyy-MM-dd', StartTime:'HHmm', EndTime:'HHmm'}]
List<Program> parseMbc(String body) => [
      for (final x in jsonDecode(body) as List)
        _prog(
          x['Title'] as String,
          _at(x['BroadDate'], _i(x['StartTime'], 0, 2), _i(x['StartTime'], 2, 4)),
          _at(x['BroadDate'], _i(x['EndTime'], 0, 2), _i(x['EndTime'], 2, 4)),
          x['Players'] as String?,
          x['Photo'],
          x['HomepageURL'],
          // 모바일: m.imbc.com/program/radio/<방송ID>. 프로그램 홈페이지가 있을 때만.
          _home(x['HomepageURL'])?.contains('//program.imbc.com/') == true && x['BroadcastID'] != null
              ? 'https://m.imbc.com/program/radio/${x['BroadcastID']}'
              : null,
        ),
    ];

/// SBS: 날짜별 파일, [{title, start_time:'HH:mm', end_time:'HH:mm'}]
List<Program> parseSbs(String body, String yyyymmdd) => [
      for (final x in jsonDecode(body) as List)
        _prog(
          x['title'] as String,
          _at(yyyymmdd, _i(x['start_time'], 0, 2), _i(x['start_time'], 3, 5)),
          _at(yyyymmdd, _i(x['end_time'], 0, 2), _i(x['end_time'], 3, 5)),
          null,
          x['program_image'],
          x['homepage_url'],
        ),
    ];

String _text(String html) => html
    .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&#39;', "'")
    .replaceAll('&quot;', '"')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 시작 시각만 있는 목록 → 끝 = 다음 프로그램 시작. 마지막은 lastEnd(없으면 버림).
/// rows: (제목, 시작, 진행자, 이미지)
List<Program> _chain(List<(String, DateTime, String, String?)> rows, [DateTime? lastEnd]) => [
      for (var i = 0; i < rows.length; i++)
        if (i + 1 < rows.length || lastEnd != null)
          Program(rows[i].$1, rows[i].$2, i + 1 < rows.length ? rows[i + 1].$2 : lastEnd!,
              host: hostOf(rows[i].$1, rows[i].$3), image: _img(rows[i].$4)),
    ];

/// BBS 라디오 편성(하루치 HTML 조각): 04:00에 시작해 다음 날 새벽까지. 시각이 줄면 날짜를 넘긴다.
List<Program> parseBbs(String html, String yyyymmdd) {
  final rows = <(String, DateTime, String, String?)>[];
  var add = 0;
  int? prev;
  for (final m in RegExp(
          r'<p>(\d\d):(\d\d)</p>\s*(?:<img src="([^"]*)">)?\s*<strong>(.*?)</strong>',
          dotAll: true)
      .allMatches(html)) {
    final h = int.parse(m[1]!);
    if (prev != null && h < prev) add = 24;
    prev = h;
    rows.add((_text(m[4]!), _at(yyyymmdd, h + add, int.parse(m[2]!)), '', m[3]));
  }
  return _chain(rows, _at(yyyymmdd, 28, 0)); // 다음 날 04:00
}

/// CBS 편성표 페이지(1주치 HTML): 날짜별 <div data-fulldate>, 줄마다 시각/제목/진행자(mc).
/// ponytail: HTML 구조가 바뀌면 빈 목록이 된다(재생에는 영향 없음).
List<Program> parseCbs(String html) {
  final days = RegExp(r'data-fulldate="(\d{8})"').allMatches(html).toList();
  final seen = <String>{};
  final rows = <(String, DateTime, String, String?)>[];
  for (var i = 0; i < days.length; i++) {
    final date = days[i][1]!;
    if (seen.contains(date)) continue;
    // 날짜 탭과 실제 표에 data-fulldate가 두 번 나온다: 줄이 있는 블록만 쓴다.
    final block = html.substring(days[i].end, i + 1 < days.length ? days[i + 1].start : html.length);
    if (!block.contains('class="time"')) continue;
    seen.add(date);
    for (final m in RegExp(r'<div class="time">(\d\d):(\d\d)</div>.*?<div class="program[^"]*">(.*?)</div>',
            dotAll: true)
        .allMatches(block)) {
      final parts = m[3]!.split('<div class="mc">');
      rows.add((_text(parts[0]), _at(date, int.parse(m[1]!), int.parse(m[2]!)),
          parts.length > 1 ? _text(parts[1]) : '', null));
    }
  }
  rows.sort((a, b) => a.$2.compareTo(b.$2));
  return _chain(rows);
}

/// TBS 편성표 페이지(하루치 HTML 표): 시각 | 제목 | 진행자. '1부', 'Express 0030' 같은 꼬리는 떼서 합친다.
List<Program> parseTbs(String html, String yyyymmdd) {
  final rows = [
    for (final m in RegExp(
            r'<tr>\s*<td>(.*?)</td>\s*<td class="tleft">(.*?)</td>\s*(?:<!--.*?-->\s*)?<td>(.*?)</td>',
            dotAll: true)
        .allMatches(html))
      if (RegExp(r'^(\d\d):(\d\d)$').firstMatch(_text(m[1]!)) case final t?)
        (
          _text(m[2]!).replaceFirst(RegExp(r'\s+(\d부|\d{1,4})$'), ''),
          _at(yyyymmdd, int.parse(t[1]!), int.parse(t[2]!)),
          _text(m[3]!),
          null,
        ),
  ];
  return _chain(rows, _at(yyyymmdd, 24, 0));
}

/// 편성표를 받을 수 있는 채널인가.
bool hasSchedule(Channel c) =>
    c.resolver != 'url' || c.id.startsWith('cbs-') || c.id.startsWith('tbs-') || c.id == 'bbs';

String _ymd(DateTime d) =>
    '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

/// CBS 전용 클라이언트: 기본 신뢰 목록 + DigiCert G5 루트 (cbs_root.dart).
http.Client cbsClient() => IOClient(HttpClient(
    context: SecurityContext(withTrustedRoots: true)
      ..setTrustedCertificatesBytes(utf8.encode(cbsRootPem))));

Future<String> _get(http.Client c, String url) async {
  final r = await c.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}');
  return utf8.decode(r.bodyBytes);
}

/// 어제+오늘 편성 (새벽 시간대가 전날 방송일에 속하는 경우 대비). 미지원 채널은 빈 목록.
// ponytail: CBS/TBS/BBS는 공개 API가 없어 홈페이지 HTML을 읽는다.
Future<List<Program>> fetchSchedule(Channel c, DateTime now) async {
  final l = (await _fetch(c, now))..sort((a, b) => a.start.compareTo(b.start));
  // 날짜별로 받은 것이 겹치면 같은 시작 시각은 하나만
  final out = <Program>[];
  for (final p in l) {
    if (out.isEmpty || out.last.start != p.start) out.add(p);
  }
  return mergeParts(out);
}

/// 날짜마다 받아 합친다. 하루가 실패해도(내일 편성이 아직 없음 등) 나머지는 쓴다.
Future<List<Program>> _perDay(
    List<String> days, Future<List<Program>> Function(String d) f) async {
  final out = <Program>[];
  for (final d in days) {
    try {
      out.addAll(await f(d));
    } catch (_) {}
  }
  return out;
}

Future<List<Program>> _fetch(Channel c, DateTime now) async {
  final client = http.Client();
  try {
    // 어제(새벽 시간대) + 오늘 + 내일(자정 넘어 '다음 프로그램')
    final days = [now.subtract(const Duration(days: 1)), now, now.add(const Duration(days: 1))]
        .map(_ymd)
        .toList();
    if (c.id.startsWith('cbs-')) {
      // 스트림 cbs939 = 음악FM 93.9, cbs981 = 표준FM 98.1 (CBS 홈페이지 플레이어와 같다)
      final type = c.id == 'cbs-939' ? 'musicFm' : 'fm';
      final cbs = cbsClient();
      try {
        return parseCbs(await _get(cbs, 'https://www.cbs.co.kr/schedule?type=$type'));
      } finally {
        cbs.close();
      }
    }
    if (c.id.startsWith('tbs-')) {
      // ponytail: TBS는 https 인증서가 깨져 있어 http만 된다 (Android는 network_security_config로 허용).
      const path = 'fm'; // eFM은 채널에서 뺐다
      return await _perDay(days,
          (d) async => parseTbs(await _get(client, 'http://tbs.seoul.kr/$path/schedule.do?onDate=$d'), d));
    }
    if (c.id == 'bbs') {
      // SchDate는 yyyy-MM-dd
      return await _perDay(
          days,
          (d) async => parseBbs(
              await _get(client,
                  'https://www.bbs.or.kr/HOME2/template/ajaxSchedule.html?CODE=WWW&SchGubun=RADIO&SchDate=${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6)}'),
              d));
    }
    switch (c.resolver) {
      case 'kbs':
        return parseKbs(await _get(client,
            'https://static.api.kbs.co.kr/mediafactory/v1/schedule/weekly?rtype=json&local_station_code=00&channel_code=${c.code}&program_planned_date_from=${days[0]}&program_planned_date_to=${days[2]}'));
      case 'mbc':
        final type = c.code == 'mfm' ? 'FM4U' : 'FM';
        return await _perDay(
            days,
            (d) async => parseMbc(
                await _get(client, 'https://control.imbc.com/Schedule/Radio?sDate=$d&sType=$type')));
      case 'sbs':
        final name = c.code == 'S07' ? 'Power' : 'Love';
        return await _perDay(
            days,
            (d) async => parseSbs(
                await _get(client,
                    'https://static.cloud.sbs.co.kr/schedule/${int.parse(d.substring(0, 4))}/${int.parse(d.substring(4, 6))}/${int.parse(d.substring(6, 8))}/$name.json'),
                d));
      default:
        return [];
    }
  } finally {
    client.close();
  }
}
