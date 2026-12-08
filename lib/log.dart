import 'dart:io';

const _release = bool.fromEnvironment('dart.vm.product');
final _t0 = DateTime.now();

/// 디버그 빌드 전용 진단 로그 파일 (Android: 앱 code_cache 폴더). 앱을 다시 열어도 남는다.
/// 꺼내기: adb exec-out run-as local.radio.app cat code_cache/radio.log
final logFile = File('${Directory.systemTemp.path}/radio.log');
var _n = 0;

/// 디버그 빌드에서만 콘솔 `[radio] 12.3s ...` + 파일 `MM-dd HH:mm:ss ...` (release에서는 무시).
void log(String m) {
  if (_release) return;
  final s = DateTime.now().difference(_t0).inMilliseconds / 1000;
  // ignore: avoid_print
  print('[radio] ${s.toStringAsFixed(1)}s $m');
  try {
    // 4MB 넘으면 radio.log.1로 넘기고 새로 (최근 하루 이틀 분량 유지)
    if (_n++ % 500 == 0 && logFile.existsSync() && logFile.lengthSync() > 4 << 20) {
      logFile.renameSync('${logFile.path}.1');
    }
    // 줄마다 열고 닫는 동기 쓰기: 파일을 열어 두지 않아야 Windows에서도 이름 바꾸기(순환)가 된다. 디버그 전용이라 느려도 괜찮다.
    final t = DateTime.now().toIso8601String().substring(5, 19).replaceFirst('T', ' ');
    logFile.writeAsStringSync('$t $m\n', mode: FileMode.append);
  } catch (_) {}
}
