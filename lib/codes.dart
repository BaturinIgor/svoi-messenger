import 'session.dart';

/// Что бывает в QR-кодах «Своих». Третий вид, приглашение, это обычная
/// строка [Invite], её же присылают текстом.
sealed class SvoiCode {
  const SvoiCode();

  static const _start = 'svoi:';
  static final _host = RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+(:\d+)?$');
  static final _name = RegExp(r'^[a-z0-9._=+-]+$');

  /// Чужой или испорченный код даёт null: в нём может быть что угодно.
  static SvoiCode? parse(String raw) {
    final text = raw.trim();
    if (!text.startsWith(_start)) {
      if (RegExp(r'\s').hasMatch(text)) return null;
      final invite = Invite.parse(text);
      // Обычная ссылка из рекламы тоже похожа на «адрес/код».
      return invite == null || text.startsWith('http')
          ? null
          : InviteCode(invite);
    }
    final parts = text.substring(_start.length).split('/');
    if (parts.length < 3 ||
        !_host.hasMatch(parts[1]) ||
        !_name.hasMatch(parts[2])) {
      return null;
    }
    return switch (parts) {
      ['who', final server, final login] => PersonCode(server, login),
      ['in', final server, final login, final token, final secret]
          when token.isNotEmpty && secret.length >= 43 =>
        EntryCode(server, login, token, secret),
      _ => null,
    };
  }
}

class InviteCode extends SvoiCode {
  final Invite invite;
  const InviteCode(this.invite);
}

/// Визитка: навёл камеру, и чат открыт.
class PersonCode extends SvoiCode {
  final String server;
  final String login;
  const PersonCode(this.server, this.login);

  String get text => 'svoi:who/$server/$login';
}

/// Вход на новом телефоне. [token] сервер принимает один раз и две минуты.
/// [secret] сервер не видит: им закрыт ключ восстановления, который новый
/// телефон заберёт после входа.
class EntryCode extends SvoiCode {
  final String server;
  final String login;
  final String token;
  final String secret;
  const EntryCode(this.server, this.login, this.token, this.secret);

  String get text => 'svoi:in/$server/$login/$token/$secret';
}
