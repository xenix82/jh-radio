import 'package:app/audio_handler.dart' show neighbor;
import 'package:app/channel.dart';
import 'package:app/favorites.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sortChannels: 즐겨찾기 먼저, 그룹마다 저장된 순서, 순서에 없는 건 원래 순서로 끝에', () {
    final all = ['a', 'b', 'c', 'd', 'e'];
    expect(sortChannels(all, {'b', 'd'}, ['e', 'd', 'a'], (s) => s), ['d', 'b', 'e', 'a', 'c']);
    expect(sortChannels(all, {}, [], (s) => s), all);
  });

  test('neighbor: 채널 사이를 돌고, 목록 밖이면 처음/끝', () {
    Channel ch(String id) => Channel(id: id, name: id, resolver: 'url', code: '');
    final l = [ch('a'), ch('b'), ch('c')];
    expect(neighbor(l, l[2], 1)?.id, 'a');
    expect(neighbor(l, l[0], -1)?.id, 'c');
    expect(neighbor(l, ch('x'), 1)?.id, 'a');
    expect(neighbor(l, null, -1)?.id, 'c');
    expect(neighbor([], l[0], 1), isNull);
  });
}
