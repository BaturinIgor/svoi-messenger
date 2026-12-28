import 'package:matrix/matrix.dart';

import 'prefs.dart';

/// Пометку «личный чат» хранит сервер, и он может поставить её на группу,
/// чтобы лишний человек сошёл за собеседника. Личным считаем только чат,
/// где не больше двоих.
extension Personal on Room {
  String? get peer {
    final marked = directChatMatrixID;
    if (marked == null) return null;
    final people =
        (summary.mJoinedMemberCount ?? 0) + (summary.mInvitedMemberCount ?? 0);
    if (people > 2) return null;
    // Число тоже присылает сервер. Сверяем его с теми, кому на самом деле
    // уходят ключи сообщений: с местным списком участников.
    final me = client.userID;
    for (final user in getParticipants([Membership.join, Membership.invite])) {
      if (user.id != marked && user.id != me) return null;
    }
    return marked;
  }

  bool get personal => peer != null;
}

/// Имя человека на экране: своё, если хозяин телефона его дал («Мама»),
/// иначе то, которым человек назвался сам.
extension Shown on User {
  String get shown => Prefs.instance.nicknames[id] ?? calcDisplayname();
}
