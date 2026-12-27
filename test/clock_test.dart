import 'dart:io';

import 'package:family_messenger/net.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('часы телефона сверяются с сервером', () {
    final real = DateTime.now().add(const Duration(minutes: 7));
    Net.checkClock(HttpDate.format(real));
    expect(Net.now().difference(real).inSeconds.abs(), lessThan(3));

    Net.checkClock(null);
    Net.checkClock('непонятно');
    expect(Net.now().difference(real).inSeconds.abs(), lessThan(3));

    Net.checkClock(HttpDate.format(DateTime.now()));
    expect(Net.now().difference(DateTime.now()).inSeconds.abs(), lessThan(1));
  });
}
