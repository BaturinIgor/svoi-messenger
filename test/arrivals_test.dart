import 'package:family_messenger/arrivals.dart';
import 'package:family_messenger/prefs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final a = Arrivals.instance;
  DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

  test('дошедшим считается всё, что отправлено не позже ответа', () {
    a.hear('@mama:x', {
      'rooms': {'!r:x': 1000},
    });
    expect(a.reached('!r:x', at(1000)), {'@mama:x'});
    expect(a.reached('!r:x', at(1001)), isEmpty);
    expect(a.reached('!other:x', at(1)), isEmpty);
  });

  test('запоздавший ответ не отменяет более новый', () {
    a.hear('@mama:x', {
      'rooms': {'!r:x': 2000},
    });
    a.hear('@mama:x', {
      'rooms': {'!r:x': 1500},
    });
    expect(a.reached('!r:x', at(2000)), {'@mama:x'});
  });

  test('чепуха в ответе ничего не ломает', () {
    a.hear('@x:x', {'rooms': 'нет', 'zone': 'нет'});
    a.hear('@x:x', {
      'rooms': {'!r:x': 'нет', 5: 5},
      'zone': 100000,
    });
    expect(a.clockOf('@x:x'), isNull);
    expect(a.reached('!r:x', at(1)), {'@mama:x'});
  });

  test('чужое время считается от своего сдвига, а скрытое пропадает', () {
    final now = DateTime.now();
    final zone = now.timeZoneOffset.inMinutes;
    a.hear('@mama:x', {'zone': zone + 120});
    final clock = a.clockOf('@mama:x', now: now)!;
    expect(clock.hour, (now.hour + 2) % 24);
    expect(clock.minute, now.minute);
    a.hear('@mama:x', {'zone': zone});
    expect(a.clockOf('@mama:x', now: now), isNull);
    a.hear('@mama:x', {'zone': zone + 120});
    a.hear('@mama:x', {'zone': null});
    expect(a.clockOf('@mama:x', now: now), isNull);
  });

  test('ночь считается по выбору человека', () {
    bool night(int hour) => Arrivals.isNight(DateTime(2026, 1, 1, hour));
    Prefs.instance.night = 1;
    expect([22, 23, 6, 7].map(night), [false, true, true, false]);
    Prefs.instance.night = 0;
    expect([21, 22, 7, 8].map(night), [false, true, true, false]);
    Prefs.instance.night = 2;
    expect([23, 0, 5, 6].map(night), [false, true, true, false]);
    Prefs.instance.night = 1;
  });
}
