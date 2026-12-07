import 'package:app/hls_relay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tsTests();
  test('parses KBS-style media playlist with relative segments', () {
    const body = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:5\n'
        '#EXT-X-MEDIA-SEQUENCE:27313881\n'
        '#EXTINF:3.989,\n2fm_27313881.aac?m=1\n'
        '#EXTINF:4.011,\n2fm_27313882.aac?m=1\n';
    final p = parsePlaylist(
        body, Uri.parse('https://2fm.example.kr/2fm_192.m3u8?Policy=x'));
    expect(p.sequence, 27313881);
    expect(p.target, const Duration(seconds: 5));
    expect(p.segments.map((u) => u.toString()), [
      'https://2fm.example.kr/2fm_27313881.aac?m=1',
      'https://2fm.example.kr/2fm_27313882.aac?m=1',
    ]);
    expect(p.variant, isNull);
  });

  test('master playlist yields first variant, no segments', () {
    const body = '#EXTM3U\r\n#EXT-X-STREAM-INF:BANDWIDTH=65555,CODECS="mp4a.40.2"\r\n'
        'chunklist.m3u8?t=abc\r\n';
    final p = parsePlaylist(
        body, Uri.parse('https://m.example.com/a/mfm.stream/playlist.m3u8?t=abc'));
    expect(p.variant.toString(),
        'https://m.example.com/a/mfm.stream/chunklist.m3u8?t=abc');
    expect(p.segments, isEmpty);
  });
}

List<int> _pkt(int pid, {required bool pusi, required List<int> payload}) {
  assert(payload.length == 184);
  return [0x47, (pusi ? 0x40 : 0) | (pid >> 8), pid & 0xff, 0x10, ...payload];
}

List<int> _pes(int sid, List<int> data) =>
    [0, 0, 1, sid, 0, 0, 0x80, 0x80, 0, ...data]; // PES header, header_data_length=0

void tsTests() {
  test('tsToAdts keeps only audio PES payload across packets', () {
    final a1 = List.filled(175, 0xA1), a2 = List.filled(184, 0xA2);
    final ts = [
      ..._pkt(0x101, pusi: true, payload: _pes(0xE0, List.filled(175, 0xEE))), // video
      ..._pkt(0x100, pusi: true, payload: _pes(0xC0, a1)),
      ..._pkt(0x101, pusi: false, payload: List.filled(184, 0xEE)),
      ..._pkt(0x100, pusi: false, payload: a2),
    ];
    expect(tsToAdts(ts), [...a1, ...a2]);
  });
}
