import 'package:shared_preferences/shared_preferences.dart';

class Favorites {
  static const _key = 'favorites';

  /// 저장값이 손상됐으면 빈 Set (앱이 죽지 않게).
  Future<Set<String>> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return (p.getStringList(_key) ?? []).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> toggle(String id) async {
    final s = await load();
    if (!s.remove(id)) s.add(id);
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, s.toList());
  }
}

/// 사용자가 끌어서 정한 채널 순서 (id 목록). 없거나 손상되면 빈 목록.
class ChannelOrder {
  static const _key = 'channel_order';

  Future<List<String>> load() async {
    try {
      return (await SharedPreferences.getInstance()).getStringList(_key) ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<String> ids) async =>
      (await SharedPreferences.getInstance()).setStringList(_key, ids);
}

/// 저장된 순서대로, 새로 추가된 채널은 원래 순서로 뒤에 붙는다.
List<T> applyOrder<T>(List<T> all, List<String> order, String Function(T) id) {
  final rank = {for (var i = 0; i < order.length; i++) order[i]: i};
  final idx = {for (var i = 0; i < all.length; i++) id(all[i]): i};
  return [...all]..sort((a, b) =>
      (rank[id(a)] ?? order.length + idx[id(a)]!)
          .compareTo(rank[id(b)] ?? order.length + idx[id(b)]!));
}

/// 보이는 목록(visible)에서 oldIndex → newIndex(제거 후 기준)로 옮긴 결과를 전체 순서(all)에 반영.
/// 즐겨찾기만 보일 때도 숨은 채널 자리는 그대로 둔다.
List<String> moveVisible(List<String> all, List<String> visible, int oldIndex, int newIndex) {
  final v = [...visible];
  final moved = v.removeAt(oldIndex);
  v.insert(newIndex, moved);
  final slots = visible.toSet();
  var k = 0;
  return [for (final id in all) slots.contains(id) ? v[k++] : id];
}
