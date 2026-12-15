import 'package:app/audio_handler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sleepLeft: 분/시간 문구, 올림', () {
    final n = DateTime(2026, 12, 15, 23);
    expect(sleepLeft(n.add(const Duration(minutes: 25)), n), '25분 뒤 종료');
    expect(sleepLeft(n.add(const Duration(seconds: 61)), n), '2분 뒤 종료');
    expect(sleepLeft(n.add(const Duration(minutes: 120)), n), '2시간 뒤 종료');
    expect(sleepLeft(n.add(const Duration(minutes: 80)), n), '1시간 20분 뒤 종료');
  });
}
