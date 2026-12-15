import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// resolver: 'kbs' | 'mbc' | 'sbs' | 'url' (resolver.dart가 재생 시점에 URL을 얻는 방식).
/// 'url'이면 code가 곧 m3u8 주소.
class Channel {
  final String id, name, resolver, code;

  /// 문자 참여 번호('#1077')와 요금 안내. 방송사 공식 페이지에서 확인된 채널만 있다.
  final String? sms, smsFee;
  const Channel({
    required this.id,
    required this.name,
    required this.resolver,
    required this.code,
    this.sms,
    this.smsFee,
  });

  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
        id: j['id'] as String,
        name: j['name'] as String,
        resolver: j['resolver'] as String,
        code: j['code'] as String,
        sms: j['sms'] as String?,
        smsFee: j['smsFee'] as String?,
      );
}

Future<List<Channel>> loadChannels() async {
  final raw = await rootBundle.loadString('assets/channels.json');
  return [
    for (final j in jsonDecode(raw) as List)
      Channel.fromJson(j as Map<String, dynamic>)
  ];
}
