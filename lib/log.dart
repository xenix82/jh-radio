const _release = bool.fromEnvironment('dart.vm.product');
final _t0 = DateTime.now();

/// 디버그 빌드에서만 `[radio] 12.3s ...` 형태로 출력 (release에서는 무시).
void log(String m) {
  if (_release) return;
  final s = DateTime.now().difference(_t0).inMilliseconds / 1000;
  // ignore: avoid_print
  print('[radio] ${s.toStringAsFixed(1)}s $m');
}
