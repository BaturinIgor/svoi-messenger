import 'package:family_messenger/last_seen.dart';
import 'package:family_messenger/ui/info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

CachedPresence _p(String? status, {bool online = false}) => CachedPresence(
  online ? PresenceType.online : PresenceType.offline,
  17,
  status,
  online,
  UserId('@mama:example.org'),
);

void main() {
  test('Фоновая связь не делает человека «только что»', () {
    final at = DateTime.now().subtract(const Duration(hours: 5));
    final p = _p(LastSeen.write(at));
    expect(LastSeen.of(p)!.difference(at).inSeconds, 0);
    expect(presenceLine(p), isNot(contains('только что')));
  });
  test('Без отметки время не выдумываем', () {
    expect(presenceLine(_p(null)), 'не в сети');
    expect(presenceLine(_p('Привет')), 'не в сети');
    expect(presenceLine(_p(LastSeen.write(null))), 'не в сети');
  });
  test('Открытое приложение: в сети', () {
    expect(presenceLine(_p(null, online: true)), 'в сети');
  });
}
