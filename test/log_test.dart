import 'package:app/log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('redactLog: 주소의 ? 뒤(토큰)를 지운다', () {
    expect(
        redactLog('retry: ClientException, uri=https://a.kr/x.m3u8?Policy=abc&Signature=zz'),
        'retry: ClientException, uri=https://a.kr/x.m3u8?…');
    expect(redactLog('play kbs-1fm'), 'play kbs-1fm');
  });
}
