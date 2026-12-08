import 'package:app/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isNewer: 태그가 더 새 버전일 때만 true', () {
    expect(isNewer('v1.2.0', '1.1.0'), isTrue);
    expect(isNewer('v1.10.0', '1.9.3'), isTrue);
    expect(isNewer('v2.0', '1.9.9'), isTrue);
    expect(isNewer('v1.1.0', '1.1.0'), isFalse);
    expect(isNewer('v1.0.9', '1.1.0'), isFalse);
    expect(isNewer('v1.1.1-fix', '1.1.0'), isTrue);
  });
}
