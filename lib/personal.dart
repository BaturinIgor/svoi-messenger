import 'package:matrix/matrix.dart';

/// Пометку «личный чат» хранит сервер, и он может поставить её на группу,
/// чтобы лишний человек сошёл за собеседника. Личным считаем только чат,
/// где не больше двоих.
extension Personal on Room {
  String? get peer {
    final marked = directChatMatrixID;
    if (marked == null) return null;
    final people =
        (summary.mJoinedMemberCount ?? 0) + (summary.mInvitedMemberCount ?? 0);
    return people <= 2 ? marked : null;
  }

  bool get personal => peer != null;
}
