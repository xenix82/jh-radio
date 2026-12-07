import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// resolver: 'kbs' | 'mbc' | 'sbs' | 'url' (resolver.dart가 재생 시점에 URL을 얻는 방식).
/// 'url'이면 code가 곧 m3u8 주소.
class Channel {
  final String id, name, resolver, code;
  const Channel({
    required this.id,
    required this.name,
    required this.resolver,
    required this.code,
  });

  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
        id: j['id'] as String,
        name: j['name'] as String,
        resolver: j['resolver'] as String,
        code: j['code'] as String,
      );
}

Future<List<Channel>> loadChannels() async {
  final raw = await rootBundle.loadString('assets/channels.json');
  return [
    for (final j in jsonDecode(raw) as List)
      Channel.fromJson(j as Map<String, dynamic>)
  ];
}
