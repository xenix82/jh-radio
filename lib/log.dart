import 'dart:io';

const _release = bool.fromEnvironment('dart.vm.product');
const _maxBytes = 2 << 20; // 넘으면 radio.log.1로 넘기고 새로: 최근 2~4MB만 남는다 (하루 이틀 분량)
final _t0 = DateTime.now();

/// 진단 로그 파일 (Android: 앱 code_cache 폴더). 앱을 다시 열어도 남는다. 배포판도 쓴다 (제목 7번 탭으로 보기).
/// 접속 주소는 직접 찍지 않는다.
/// 꺼내기: adb exec-out run-as io.github.xenix82.moonlightradio cat code_cache/radio.log
final logFile = File('${Directory.systemTemp.path}/radio.log');
var _n = 0;

/// 주소의 `?` 뒤(서명 토큰 등)는 파일에 남기지 않는다.
String redactLog(String m) => m.replaceAllMapped(RegExp(r'(https?://[^\s?]+)\?\S*'), (x) => '${x[1]}?…');

/// 파일 `MM-dd HH:mm:ss ...` + (디버그 빌드만) 콘솔 `[radio] 12.3s ...`.
void log(String m) {
  if (!_release) {
    final s = DateTime.now().difference(_t0).inMilliseconds / 1000;
    // ignore: avoid_print
    print('[radio] ${s.toStringAsFixed(1)}s $m');
  }
  try {
    if (_n++ % 200 == 0 && logFile.existsSync() && logFile.lengthSync() > _maxBytes) {
      logFile.renameSync('${logFile.path}.1');
    }
    // 줄마다 열고 닫는 동기 쓰기: 파일을 열어 두지 않아야 Windows에서도 이름 바꾸기(순환)가 된다. 디버그 전용이라 느려도 괜찮다.
    final t = DateTime.now().toIso8601String().substring(5, 19).replaceFirst('T', ' ');
    logFile.writeAsStringSync('$t ${redactLog(m)}\n', mode: FileMode.append);
  } catch (_) {}
}
