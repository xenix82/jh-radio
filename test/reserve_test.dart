import 'package:app/channel.dart';
import 'package:app/reserve.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Reserve: JSON 왕복 (Kotlin과 주고받는 형식)', () {
    final r = Reserve(id: '1', hour: 6, minute: 30, days: {5, 1}, channel: 'kbs-2fm', volume: 40, on: false);
    expect(r.toJson(), {'id': '1', 'h': 6, 'm': 30, 'days': [1, 5], 'ch': 'kbs-2fm', 'vol': 40, 'on': false});
    final b = Reserve.fromJson(r.toJson());
    expect(b.toJson(), r.toJson());
    expect(b.time, '06:30');
  });

  test('daysLabel', () {
    expect(daysLabel({1, 2, 3, 4, 5, 6, 7}), '매일');
    expect(daysLabel({1, 2, 3, 4, 5}), '평일');
    expect(daysLabel({6, 7}), '주말');
    expect(daysLabel({5, 1, 3}), '월·수·금');
  });

  test('다음 예약 문구: 오늘/내일/요일, 채널명', () {
    final now = DateTime(2026, 12, 16, 22, 0); // 수
    expect(nextTimeLabel(DateTime(2026, 12, 16, 23, 30), now), '23:30');
    expect(nextTimeLabel(DateTime(2026, 12, 17, 7, 0), now), '내일 07:00');
    expect(nextTimeLabel(DateTime(2026, 12, 19, 7, 5), now), '토요일 07:05');
    expect(reserveSummary(null, const [], now), '켜진 예약이 없어요');
    final ch = [Channel(id: 'a', name: 'KBS 쿨FM', resolver: 'kbs', code: '25')];
    expect(reserveSummary(NextReserve(DateTime(2026, 12, 17, 7), 'a'), ch, now), '다음 · 내일 07:00 · KBS 쿨FM');
  });
}
