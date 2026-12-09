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

/// 채널을 넘길 때 음성으로 채널명/프로그램명 안내 (화면이 꺼졌을 때). 기본 켬.
class Announce {
  static const _key = 'announce';

  Future<bool> load() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_key) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> save(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_key, v);
}

/// 목록에서 눌러 재생한 채널 id, 최근 것이 앞. 없거나 손상되면 빈 목록.
class RecentPlays {
  static const _key = 'recent_plays';

  Future<List<String>> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove('channel_order'); // 예전 드래그 순서 (더 이상 안 씀)
      return p.getStringList(_key) ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<String> ids) async =>
      (await SharedPreferences.getInstance()).setStringList(_key, ids);
}

/// 즐겨찾기 먼저, 각 그룹 안은 최근 재생 순. 재생한 적 없는 채널은 원래 순서로 그룹 끝에.
List<T> sortChannels<T>(
    List<T> all, Set<String> favs, List<String> recent, String Function(T) id) {
  int rank(T c) {
    final r = recent.indexOf(id(c));
    return r >= 0 ? r : recent.length + all.indexOf(c);
  }

  int group(T c) => favs.contains(id(c)) ? 0 : 1;
  return [...all]..sort((a, b) =>
      group(a) != group(b) ? group(a) - group(b) : rank(a).compareTo(rank(b)));
}
