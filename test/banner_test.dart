import 'dart:ui' as ui;

import 'package:app/banner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('배너: 재생/정지의 모든 동작 프레임이 예외 없이 그려진다', () {
    for (final playing in [true, false]) {
      for (var f = 0; f < 1500; f++) {
        final rec = ui.PictureRecorder();
        BannerPainter(ValueNotifier(f), playing).paint(ui.Canvas(rec), const ui.Size(400, 175));
        rec.endRecording().dispose();
      }
    }
  });

  test('달 위상: 기준 삭은 0, 반 삭망월 뒤는 보름', () {
    final newMoon = DateTime.utc(2000, 1, 6, 18, 14);
    expect(moonPhase(newMoon), closeTo(0, 1e-9));
    expect(moonPhase(newMoon.add(const Duration(days: 14, hours: 18, minutes: 22))), closeTo(.5, .001));
  });
}
