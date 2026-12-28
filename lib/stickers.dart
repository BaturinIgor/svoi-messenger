import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// Наборы лежат в самом приложении, по сети уходит только название стикера:
/// `набор/номер`. Поэтому отправка мгновенная и не тратит трафик.
class StickerPack {
  final String id;
  final String title;
  final List<String> stickers;
  const StickerPack(this.id, this.title, this.stickers);
}

class Stickers {
  Stickers._();
  static final instance = Stickers._();

  static const messageType = 'ru.svoi.sticker';
  static const _titles = {
    'cute': 'Тюленёнок',
    'cats': 'Хмурый кот',
    'dogs': 'Корги',
    'hamster': 'Вязаный хомяк',
    'funny': 'Картошка',
    'dino': 'Динозаврик',
    'cringe': 'Голубь-пижон',
    'glossy': 'Смайлы и подарки',
  };
  static final _name = RegExp(r'^assets/stickers/([a-z]+)/(\d+)\.webp$');

  List<StickerPack> packs = const [];

  Future<void> load() async {
    final assets = await AssetManifest.loadFromAssetBundle(rootBundle);
    packs = arrange(assets.listAssets());
  }

  static List<StickerPack> arrange(Iterable<String> assets) {
    final found = <String, List<int>>{};
    for (final asset in assets) {
      final match = _name.firstMatch(asset);
      if (match == null || !_titles.containsKey(match[1])) continue;
      (found[match[1]!] ??= []).add(int.parse(match[2]!));
    }
    return [
      for (final MapEntry(key: id, value: title) in _titles.entries)
        if (found[id] case final numbers?)
          StickerPack(id, title, [for (final n in numbers..sort()) '$id/$n']),
    ];
  }

  /// Файл стикера из сообщения. Чужое название не должно открыть что угодно,
  /// поэтому принимаются только стикеры, которые есть в приложении.
  String? assetOf(Event event) {
    if (event.messageType != messageType) return null;
    final id = event.content['sticker'];
    return id is String && has(id) ? path(id) : null;
  }

  bool has(String id) => packs.any((p) => p.stickers.contains(id));

  static String path(String id) => 'assets/stickers/$id.webp';

  static Map<String, Object?> content(String id) => {
    'msgtype': messageType,
    'body': 'Стикер',
    'sticker': id,
  };
}
