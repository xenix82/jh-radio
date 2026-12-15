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

/// 켜고 끄는 설정 하나. 읽기/쓰기가 깨져도 기본값으로.
class BoolPref {
  final String key;
  final bool def;
  const BoolPref(this.key, this.def);

  Future<bool> load() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(key) ?? def;
    } catch (_) {
      return def;
    }
  }

  Future<void> save(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(key, v);
}

/// 숫자 설정 하나 (없거나 깨지면 null).
class IntPref {
  final String key;
  const IntPref(this.key);

  Future<int?> load() async {
    try {
      return (await SharedPreferences.getInstance()).getInt(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(int v) async => (await SharedPreferences.getInstance()).setInt(key, v);
}

/// 글자 설정 하나 (없거나 깨지면 null).
class StringPref {
  final String key;
  const StringPref(this.key);

  Future<String?> load() async {
    try {
      return (await SharedPreferences.getInstance()).getString(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String v) async => (await SharedPreferences.getInstance()).setString(key, v);
}

/// 마지막으로 재생한 채널 id: 채널이 없는 상태에서 재생을 누르면 이걸 켠다.
const lastChannelPref = StringPref('last_channel');

/// 슬립 타이머에서 마지막으로 직접 입력한 분.
const sleepCustomPref = IntPref('sleep_custom');

/// 화면 음성 안내 (화면이 꺼진 채 채널을 넘길 때). 기본 켬.
const announcePref = BoolPref('announce', true);

/// 이어폰/블루투스 연결이 끊기면 재생을 멈추고 앱 종료. 기본 켬.
const exitOnUnplugPref = BoolPref('exit_on_unplug', true);

/// 내가 정한 채널 순서 (id 목록). 없거나 손상되면 빈 목록 = channels.json 순서.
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

/// 즐겨찾기 먼저, 각 그룹 안은 내가 정한 순서. 순서에 없는 채널(새 채널)은 원래 순서로 그룹 끝에.
List<T> sortChannels<T>(
    List<T> all, Set<String> favs, List<String> order, String Function(T) id) {
  int rank(T c) {
    final r = order.indexOf(id(c));
    return r >= 0 ? r : order.length + all.indexOf(c);
  }

  int group(T c) => favs.contains(id(c)) ? 0 : 1;
  return [...all]..sort((a, b) =>
      group(a) != group(b) ? group(a) - group(b) : rank(a).compareTo(rank(b)));
}
