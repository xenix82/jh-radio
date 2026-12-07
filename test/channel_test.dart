import 'package:app/channel.dart';
import 'package:app/resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses channel json', () {
    final c = Channel.fromJson(
        {'id': 'kbs1', 'name': 'KBS 1', 'resolver': 'kbs', 'code': '21'});
    expect(c.id, 'kbs1');
    expect(c.code, '21');
  });

  test('parseKbs picks radio item, not bora', () {
    const body =
        '{"channel_item":[{"media_type":"radio","service_url":"https://r"},'
        '{"media_type":"bora","service_url":"https://b"}]}';
    expect(parseKbs(body), 'https://r');
  });

  test('parseKbs throws when no radio item', () {
    expect(() => parseKbs('{"channel_item":[]}'), throwsStateError);
  });

  test('parseMbc trims and rejects non-url', () {
    expect(parseMbc(' https://m/x.m3u8\n'), 'https://m/x.m3u8');
    expect(() => parseMbc('error'), throwsFormatException);
  });

  test('parseSbs reads mediaurl', () {
    const body =
        '{"onair":{"source":{"mediasource":{"mediaurl":"https://s/p.m3u8"}}}}';
    expect(parseSbs(body), 'https://s/p.m3u8');
  });
}
