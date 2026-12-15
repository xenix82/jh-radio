import 'package:app/channel.dart';
import 'package:app/resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses channel json', () {
    final c = Channel.fromJson(
        {'id': 'kbs1', 'name': 'KBS 1', 'resolver': 'kbs', 'code': '21'});
    expect(c.id, 'kbs1');
    expect(c.code, '21');
    expect(c.sms, isNull);
  });

  test('channels.json: 문자 번호는 #숫자, 요금 문구는 번호가 있을 때만', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final all = await loadChannels();
    final withSms = all.where((c) => c.sms != null).toList();
    expect(withSms.map((c) => c.id), ['kbs-1radio', 'kbs-2radio', 'kbs-1fm', 'kbs-2fm', 'mbc-fm4u', 'mbc-sfm', 'sbs-power', 'sbs-love', 'cbs-939', 'cbs-981', 'tbs-fm', 'bbs']);
    for (final c in all) {
      if (c.sms != null) expect(c.sms, matches(RegExp(r'^#\d{4}$')));
      if (c.sms == null) expect(c.smsFee, isNull);
    }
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
