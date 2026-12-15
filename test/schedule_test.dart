import 'package:app/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('currentProgram picks program containing now', () {
    final l = [
      Program('A', DateTime(2026, 12, 7, 9), DateTime(2026, 12, 7, 10)),
      Program('B', DateTime(2026, 12, 7, 10), DateTime(2026, 12, 7, 11)),
    ];
    expect(currentProgram(l, DateTime(2026, 12, 7, 10, 0))?.title, 'B');
    expect(currentProgram(l, DateTime(2026, 12, 7, 12)), isNull);
  });

  test('MBC midnight crossing: 23:00-01:00 contains 00:30 next day', () {
    const body = '[{"Title":"심야","BroadDate":"2026-12-07","StartTime":"2300","EndTime":"0100"}]';
    final p = parseMbc(body).single;
    expect(p.end, DateTime(2026, 12, 8, 1));
    expect(currentProgram([p], DateTime(2026, 12, 8, 0, 30))?.title, '심야');
  });

  test('KBS parses service date/time incl. 24h+', () {
    const body = '[{"schedules":[{"program_title":"상쾌한 아침","service_date":"20261207",'
        '"service_start_time":"05000000","service_end_time":"05590000"},'
        '{"program_title":"새벽","service_date":"20261207",'
        '"service_start_time":"24000000","service_end_time":"25000000"}]}]';
    final l = parseKbs(body);
    expect(l[0].start, DateTime(2026, 12, 7, 5));
    expect(l[0].end, DateTime(2026, 12, 7, 5, 59));
    expect(l[1].start, DateTime(2026, 12, 8, 0));
  });

  test('SBS parses HH:mm on given date', () {
    const body = '[{"title":"애프터클럽","start_time":"01:00","end_time":"03:00"}]';
    final p = parseSbs(body, '20261207').single;
    expect(p.start, DateTime(2026, 12, 7, 1));
    expect(p.end, DateTime(2026, 12, 7, 3));
  });

  test('hostOf: API 값 우선, 없으면 제목에서', () {
    expect(hostOf('배철수의 음악캠프', ' 배철수 '), '배철수');
    expect(hostOf('두시의 데이트 안영미입니다', ''), '안영미');
    expect(hostOf('김이나의 별이 빛나는 밤에', null), '김이나');
    expect(hostOf('정오의 희망곡', ''), '');
  });

  test('mergeParts: 이어진 같은 제목은 합치고, 끊기면 따로', () {
    final d = DateTime(2026, 12, 7);
    final l = mergeParts([
      Program('A', d.add(const Duration(hours: 9)), d.add(const Duration(hours: 9, minutes: 30))),
      Program('A', d.add(const Duration(hours: 9, minutes: 30)), d.add(const Duration(hours: 10))),
      Program('B', d.add(const Duration(hours: 10)), d.add(const Duration(hours: 11))),
      Program('A', d.add(const Duration(hours: 11)), d.add(const Duration(hours: 12))),
    ]);
    expect(l.map((p) => p.title), ['A', 'B', 'A']);
    expect(l.first.end, d.add(const Duration(hours: 10)));
  });

  test('SBS 이미지: http는 https로, 빈 값은 null', () {
    const body = '[{"title":"A","start_time":"01:00","end_time":"02:00","program_image":"http://img2.sbs.co.kr/a.jpg"},'
        '{"title":"B","start_time":"02:00","end_time":"03:00","program_image":""}]';
    final l = parseSbs(body, '20261207');
    expect(l[0].image, 'https://img2.sbs.co.kr/a.jpg');
    expect(l[1].image, isNull);
  });

  test('CBS: 날짜 탭은 건너뛰고 표에서 시각/제목/진행자, 끝=다음 시작', () {
    const html = '<div data-fulldate="20261207"></div>'
        '<div class="swiper-slide" data-fulldate="20261207"><ul>'
        '<li><div class="time">04:00</div><div class="program"><a href="#">새아침입니다</a> <div class="mc">김주영 목사</div></div></li>'
        '<li><div class="time">05:00</div><div class="program text-gray"><!-- x --> 찬송의 향기 (재) </div></li>'
        '<li><div class="time">06:00</div><div class="program">끝</div></li></ul>';
    final l = parseCbs(html);
    expect(l.map((p) => p.title), ['새아침입니다', '찬송의 향기 (재)']);
    expect(l[0].host, '김주영 목사');
    expect(l[0].end, DateTime(2026, 12, 7, 5));
  });

  test('TBS: 표에서 읽고 1부/2부 꼬리를 떼서 합친다, 마지막은 자정까지', () {
    const html = '<tr><td><a href="#">22:00</a></td><td class="tleft"><a href="#">달콤한 밤 1부</a></td>'
        '<!-- 진행자 --><td>김상아</td></tr>'
        '<tr><td><a href="#">22:30</a></td><td class="tleft"><a href="#">달콤한 밤 2부</a></td><td>김상아</td></tr>';
    final l = mergeParts(parseTbs(html, '20261207'));
    expect(l.single.title, '달콤한 밤');
    expect(l.single.host, '김상아');
    expect(l.single.end, DateTime(2026, 12, 8));
  });

  test('BBS: 자정 넘긴 시각은 다음 날, 이미지 포함, 마지막은 다음 날 04:00', () {
    const html = '<p>23:00</p> <img src="https://m.bbsi.co.kr/a.png"> <strong>밤</strong>'
        '<p>01:00</p><strong>새벽</strong>';
    final l = parseBbs(html, '20261207');
    expect(l[0].image, 'https://m.bbsi.co.kr/a.png');
    expect(l[0].end, DateTime(2026, 12, 8, 1));
    expect(l[1].end, DateTime(2026, 12, 8, 4));
  });

  test('홈페이지: 있으면 https로, 없거나 이상하면 null, 30분 합치기에서도 유지', () {
    const body = '[{"Title":"A","BroadDate":"2026-12-07","StartTime":"0900","EndTime":"1000","HomepageURL":"http://program.imbc.com/x","BroadcastID":"123"},'
        '{"Title":"B","BroadDate":"2026-12-07","StartTime":"1000","EndTime":"1100","HomepageURL":""},'
        '{"Title":"C","BroadDate":"2026-12-07","StartTime":"1100","EndTime":"1200"}]';
    final l = parseMbc(body);
    expect(l[0].home, 'https://program.imbc.com/x');
    expect(l[0].homeMobile, "https://m.imbc.com/program/radio/123");
    expect(l[1].home, isNull);
    expect(l[2].home, isNull);
    final m = mergeParts([l[0], Program('A', l[0].end, l[0].end.add(const Duration(hours: 1)), home: l[0].home)]);
    expect(m.single.home, 'https://program.imbc.com/x');
  });

  test('mobileHome: KBS/SBS만 모바일 주소로', () {
    expect(mobileHome('https://program.kbs.co.kr/1fm/radio/sangclassic'),
        'https://program.kbs.co.kr/1fm/radio/sangclassic/mobile/index.html');
    expect(mobileHome('https://programs.sbs.co.kr/radio/cinetown2l'),
        'https://m.programs.sbs.co.kr/radio/cinetown2l');
    expect(mobileHome('https://program.imbc.com/radio/hellom'), 'https://program.imbc.com/radio/hellom');
  });

  test('CBS 루트 인증서 PEM이 올바르다 (잘못이면 예외)', () {
    expect(cbsClient, returnsNormally);
  });
}
