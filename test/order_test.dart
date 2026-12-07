import 'package:app/audio_handler.dart' show neighbor;
import 'package:app/channel.dart';
import 'package:app/favorites.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('applyOrder: 저장된 순서 우선, 새 채널은 뒤에 원래 순서로', () {
    expect(applyOrder(['a', 'b', 'c', 'd'], ['c', 'a'], (s) => s), ['c', 'a', 'b', 'd']);
  });
  test('moveVisible: 보이는 것만 옮기고 숨은 자리는 유지', () {
    // b,d만 보임. d를 맨 앞으로.
    expect(moveVisible(['a', 'b', 'c', 'd'], ['b', 'd'], 1, 0), ['a', 'd', 'c', 'b']);
    // 전체에서 a를 c 뒤로 (newIndex는 제거 후 기준)
    expect(moveVisible(['a', 'b', 'c'], ['a', 'b', 'c'], 0, 2), ['b', 'c', 'a']);
  });

  test('neighbor: 즐겨찾기 사이를 돌고, 목록 밖이면 처음/끝', () {
    Channel ch(String id) => Channel(id: id, name: id, resolver: 'url', code: '');
    final l = [ch('a'), ch('b'), ch('c')];
    expect(neighbor(l, l[2], 1)?.id, 'a');
    expect(neighbor(l, l[0], -1)?.id, 'c');
    expect(neighbor(l, ch('x'), 1)?.id, 'a');
    expect(neighbor(l, null, -1)?.id, 'c');
    expect(neighbor([], l[0], 1), isNull);
  });
}
