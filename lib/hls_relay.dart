import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'log.dart';

// media_kit의 libmpv에는 FFmpeg hls demuxer가 없어서 m3u8을 열면 첫 세그먼트 몇 개만
// 재생하고 멈춘다. 그래서 앱이 직접 m3u8을 주기적으로 읽어 새 세그먼트를 이어 붙이고,
// 127.0.0.1의 연속 스트림(인터넷 라디오와 같은 형태)으로 플레이어에 넘긴다.

class MediaPlaylist {
  final int sequence;
  final Duration target;
  final List<Uri> segments;
  final Uri? variant; // master playlist면 첫 하위 재생목록
  const MediaPlaylist(this.sequence, this.target, this.segments, this.variant);
}

MediaPlaylist parsePlaylist(String body, Uri base) {
  var seq = 0, target = 4;
  final segs = <Uri>[];
  Uri? variant;
  var nextIsVariant = false;
  for (final raw in body.split('\n')) {
    final l = raw.trim();
    if (l.isEmpty) continue;
    if (l.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
      seq = int.parse(l.split(':')[1]);
    } else if (l.startsWith('#EXT-X-TARGETDURATION:')) {
      target = int.parse(l.split(':')[1]);
    } else if (l.startsWith('#EXT-X-STREAM-INF')) {
      nextIsVariant = true;
    } else if (!l.startsWith('#')) {
      final u = base.resolve(l);
      if (nextIsVariant) {
        variant ??= u;
        nextIsVariant = false;
      } else {
        segs.add(u);
      }
    }
  }
  return MediaPlaylist(seq, Duration(seconds: target), segs, variant);
}

/// MPEG-TS 세그먼트에서 오디오 PES(stream_id 0xC0~0xDF) 페이로드만 꺼내 이어 붙인다.
/// SBS처럼 TS로 오는 AAC를 ADTS 스트림으로 바꾸는 용도 (libmpv에 mpegts demuxer 없음).
List<int> tsToAdts(List<int> ts) {
  final out = <int>[];
  int? audioPid;
  for (var i = 0; i + 188 <= ts.length; i += 188) {
    if (ts[i] != 0x47) continue;
    final pid = ((ts[i + 1] & 0x1f) << 8) | ts[i + 2];
    final pusi = ts[i + 1] & 0x40 != 0;
    final afc = (ts[i + 3] >> 4) & 3;
    if (afc & 1 == 0) continue; // payload 없음
    var p = i + 4 + (afc & 2 != 0 ? 1 + ts[i + 4] : 0);
    final end = i + 188;
    if (p >= end) continue;
    if (pusi && ts[p] == 0 && ts[p + 1] == 0 && ts[p + 2] == 1) {
      final sid = ts[p + 3];
      if (audioPid == null && sid >= 0xC0 && sid <= 0xDF) audioPid = pid;
      if (pid != audioPid) continue;
      p += 9 + ts[p + 8]; // PES 헤더 건너뜀
    }
    if (pid == audioPid && p < end) out.addAll(ts.sublist(p, end));
  }
  return out;
}

Future<List<int>> _get(http.Client c, Uri u) async {
  final r = await c.get(u).timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}', uri: u);
  return r.bodyBytes;
}

/// 한 번에 한 채널만 중계. start를 다시 부르면 이전 중계는 끊긴다.
// ponytail: 토큰 만료(KBS ~48h, SBS ~12h) 시 재발급 없이 스트림 종료. 장시간 연속 재생이 필요하면 resolver 재호출 추가.
class HlsRelay {
  HttpServer? _server;
  int _gen = 0;

  Future<String> start(String m3u8) async {
    final gen = ++_gen;
    await _server?.close(force: true);
    final server = _server =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      log('relay request ${req.method} range=${req.headers.value('range')}');
      _pump(req.response, Uri.parse(m3u8), gen);
    });
    return 'http://127.0.0.1:${server.port}/live';
  }

  Future<void> stop() async {
    _gen++;
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _pump(HttpResponse res, Uri url, int gen) async {
    final client = http.Client();
    var last = -1; // 마지막으로 보낸 세그먼트 시퀀스 번호
    var started = false;
    try {
      while (gen == _gen) {
        final pl = parsePlaylist(
            String.fromCharCodes(await _get(client, url)), url);
        if (pl.variant != null) {
          url = pl.variant!;
          continue;
        }
        log('relay poll seq ${pl.sequence}..${pl.sequence + pl.segments.length - 1} last=$last');
        // 첫 요청은 라이브 끝에서 ~12초 분량 전부터 (끊김 방지용 버퍼).
        // SBS처럼 세그먼트가 긴 경우 처음에 너무 많이(30초+) 보내면 mpv가 이후 읽기를 멈췄다.
        if (last < 0) {
          final back = (12 / pl.target.inSeconds).ceil().clamp(1, pl.segments.length);
          last = pl.sequence + pl.segments.length - 1 - back;
        }
        for (var i = 0; i < pl.segments.length; i++) {
          final s = pl.sequence + i;
          if (s <= last) continue;
          var bytes = await _get(client, pl.segments[i]);
          if (pl.segments[i].path.endsWith('.ts')) bytes = tsToAdts(bytes);
          if (gen != _gen) return;
          if (!started) {
            res.bufferOutput = false;
            res.headers.contentType = ContentType.parse('audio/aac');
            started = true;
          }
          res.add(bytes);
          await res.flush();
          last = s;
          log('relay seg $s ${bytes.length}B (playlist ${pl.segments.length} segs, target ${pl.target.inSeconds}s)');
        }
        await Future<void>.delayed(pl.target ~/ 2);
      }
    } catch (e) {
      log('relay end: $e');
      // 플레이어가 연결을 끊었거나 네트워크 오류: 스트림 종료 -> 플레이어가 completed/error로 처리
    } finally {
      client.close();
      try {
        await res.close();
      } catch (_) {}
    }
  }
}
