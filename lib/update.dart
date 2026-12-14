import 'dart:convert';
import 'dart:io' show Platform, Process;

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'audio_handler.dart' show songChannel;
import 'log.dart';

/// GitHub 최신 릴리스. 이 앱보다 새것이면 (버전, 받을 주소), 아니면/실패하면 null.
/// Android는 apk를 바로 받고, Windows는 릴리스 페이지를 연다.
Future<(String, String)?> checkUpdate() async {
  try {
    final r = await http
        .get(Uri.parse('https://api.github.com/repos/xenix82/moonlight-radio/releases/latest'))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final tag = j['tag_name'] as String;
    final mine = (await PackageInfo.fromPlatform()).version;
    if (!isNewer(tag, mine)) return null;
    final apk = (j['assets'] as List)
        .map((a) => a['browser_download_url'] as String)
        .where((u) => u.endsWith('.apk'))
        .firstOrNull;
    final url = Platform.isAndroid && apk != null ? apk : j['html_url'] as String;
    return (tag.replaceFirst(RegExp('^v'), ''), url);
  } catch (e) {
    log('update check 실패: $e'); // 오프라인 등: 조용히 넘어간다
    return null;
  }
}

/// 'v1.2.0' > '1.1.0' 이면 true. 각 조각의 앞쪽 숫자만 본다 ('1-fix' → 1, 숫자 없으면 0).
bool isNewer(String tag, String current) {
  List<int> parts(String v) => v
      .replaceFirst(RegExp('^v'), '')
      .split('.')
      .map((s) => int.tryParse(RegExp(r'^\d+').stringMatch(s) ?? '') ?? 0)
      .toList();
  final a = parts(tag), b = parts(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// 브라우저로 연다 (Android: apk 다운로드 → 알림에서 눌러 설치). 실패하면 로그만.
Future<void> openUrl(String url) async {
  try {
    if (Platform.isAndroid) {
      if (await songChannel.invokeMethod<bool>('open', url) != true) log('open: 열 앱 없음');
    } else {
      await Process.run('explorer.exe', [url]);
    }
  } catch (e) {
    log('open 실패: $e');
  }
}
