import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Одно место для секретов телефона. На iPhone они не уходят в резервную копию
/// и на другие устройства. На Android сбой чтения не стирает их: иначе вместе
/// с ключом базы пропала бы переписка.
const secureStore = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);
