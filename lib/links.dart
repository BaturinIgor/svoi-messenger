/// Кусок текста сообщения. У ссылки есть адрес, куда она ведёт.
typedef Piece = ({String text, Uri? link});

final _link = RegExp(r'(?:https?://|www\.)[^\s<>«»"]+', caseSensitive: false);

/// Делит текст на обычные куски и ссылки. Точка или скобка после ссылки
/// остаётся в тексте.
List<Piece> findLinks(String text) {
  final pieces = <Piece>[];
  var from = 0;
  for (final match in _link.allMatches(text)) {
    var url = match[0]!;
    while (url.isNotEmpty &&
        (RegExp(r'[.,!?;:…\]]$').hasMatch(url) ||
            (url.endsWith(')') && !url.contains('(')))) {
      url = url.substring(0, url.length - 1);
    }
    final uri = Uri.tryParse(
      url.toLowerCase().startsWith('www.') ? 'https://$url' : url,
    );
    if (uri == null || !uri.host.contains('.')) continue;
    if (match.start > from) {
      pieces.add((text: text.substring(from, match.start), link: null));
    }
    pieces.add((text: url, link: uri));
    from = match.start + url.length;
  }
  if (from < text.length) pieces.add((text: text.substring(from), link: null));
  return pieces;
}
