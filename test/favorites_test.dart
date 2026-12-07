import 'package:app/favorites.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('toggle adds then removes id', () async {
    SharedPreferences.setMockInitialValues({});
    final f = Favorites();
    await f.toggle('kbs-1fm');
    expect(await f.load(), {'kbs-1fm'});
    await f.toggle('kbs-1fm');
    expect(await f.load(), isEmpty);
  });

  test('load ignores corrupted value', () async {
    SharedPreferences.setMockInitialValues({'favorites': 'not-a-list'});
    expect(await Favorites().load(), isEmpty);
  });
}
