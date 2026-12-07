import 'dart:convert';

import 'package:http/http.dart' as http;

import 'channel.dart';

// 방송사 스트림 URL은 서명/토큰이 붙어 만료되므로 재생할 때마다 받아온다.
String parseKbs(String body) {
  final items = (jsonDecode(body) as Map)['channel_item'] as List;
  return items.firstWhere((i) => i['media_type'] == 'radio')['service_url']
      as String;
}

String parseMbc(String body) {
  final u = body.trim();
  if (!u.startsWith('http')) throw FormatException('MBC 응답 이상: $u');
  return u;
}

String parseSbs(String body) =>
    ((jsonDecode(body) as Map)['onair']['source']['mediasource']['mediaurl'])
        as String;

/// 실패 시 예외를 던진다. 호출부(UI)가 잡아서 에러 표시.
Future<String> resolveStreamUrl(Channel c, {http.Client? client}) async {
  if (c.resolver == 'url') return c.code; // 토큰 없는 고정 주소 (TBS/BBS/CBS)
  final (url, referer, parse) = switch (c.resolver) {
    'kbs' => (
        'https://cfpwwwapi.kbs.co.kr/api/v1/landing/live/channel_code/${c.code}',
        'https://onair.kbs.co.kr/',
        parseKbs
      ),
    'mbc' => (
        'https://sminiplay.imbc.com/aacplay.ashx?agent=webapp&channel=${c.code}',
        'https://onair.imbc.com/',
        parseMbc
      ),
    'sbs' => (
        'https://apis.sbs.co.kr/play-api/1.0/onair/channel/${c.code}?v_type=2&platform=pcweb&protocol=hls&ssl=Y&jwt-token=&rnd=1',
        'https://play.sbs.co.kr/',
        parseSbs
      ),
    _ => throw ArgumentError('알 수 없는 resolver: ${c.resolver}'),
  };
  final r = await (client ?? http.Client())
      .get(Uri.parse(url), headers: {'Referer': referer}).timeout(
          const Duration(seconds: 10));
  if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}');
  return parse(utf8.decode(r.bodyBytes));
}
