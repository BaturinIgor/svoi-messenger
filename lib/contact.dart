import 'package:matrix/matrix.dart';

/// Контакт в чате: родной присылает человека, и ему можно сразу написать.
abstract class ContactCard {
  static const messageType = 'ru.svoi.contact';

  /// [name]: имя, которым человек назвал себя сам. Своё прозвище для него
  /// никому не уходит.
  static Map<String, Object?> content(String id, String name) => {
    'msgtype': messageType,
    // Это увидят те, у кого приложение ещё старое.
    'body': 'Контакт: $name, логин ${UserId(id).localpart}',
    'user': id,
    'name': name,
  };

  /// Чужая запись может содержать что угодно. Люди с других серверов сюда не
  /// попадают: написать им всё равно нельзя.
  static ({String id, String name})? of(Event event) {
    if (event.messageType != messageType) return null;
    final id = event.content['user'];
    final name = event.content['name'];
    final domain = event.room.client.userID?.domain;
    if (id is! String || domain == null) return null;
    if (!RegExp('^@[a-z0-9._=/+-]+:${RegExp.escape(domain)}\$').hasMatch(id)) {
      return null;
    }
    final said = name is String ? name.trim() : '';
    return (
      id: id,
      name: said.isEmpty
          ? UserId(id).localpart
          : said.length > 60
          ? '${said.substring(0, 60)}…'
          : said,
    );
  }
}
