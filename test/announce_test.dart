import 'package:app/audio_handler.dart' show announceText;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('announceText: 채널명 + 프로그램, 정보 없으면 채널명만', () {
    expect(announceText('KBS 쿨FM', '폴킴의 가요광장'), 'KBS 쿨FM. 폴킴의 가요광장');
    expect(announceText('KBS 쿨FM', 'KBS 쿨FM'), 'KBS 쿨FM');
  });
}
