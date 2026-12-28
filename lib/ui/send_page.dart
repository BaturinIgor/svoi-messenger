import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../media.dart';
import '../photos.dart';
import 'theme.dart';
import 'icons.dart';

/// Файл из галереи, камеры или папки, ещё не прочитанный в память.
typedef Picked = ({
  String path,
  String name,
  String? type,
  Future<Uint8List> Function() read,
  Future<int> Function() size,
});

bool isVideo(Picked file) => file.type?.startsWith('video/') ?? false;

/// Последний взгляд перед отправкой: убрать лишнее, добавить подпись.
Future<({List<Picked> files, String caption})?> reviewPictures(
  BuildContext context,
  List<Picked> files,
  String to,
) => Navigator.of(context).push(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _SendPage(files, to),
  ),
);

class _SendPage extends StatefulWidget {
  final List<Picked> files;
  final String to;
  const _SendPage(this.files, this.to);

  @override
  State<_SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<_SendPage> {
  late final _files = [...widget.files];
  late final _looks = {for (final f in widget.files) f: _look(f)};
  final _caption = TextEditingController();
  final _pages = PageController();
  int _at = 0;

  /// Картинка размером с экран: десять полных снимков память не выдержит.
  /// Готовим по два: каждый снимок сначала раскрывается в памяти целиком.
  static final _turns = [Future<void>.value(), Future<void>.value()];
  static int _turn = 0;

  static Future<Uint8List?> _look(Picked file) {
    final lane = _turn++ % _turns.length;
    final look = _turns[lane].then((_) => _make(file));
    _turns[lane] = look;
    return look;
  }

  static Future<Uint8List?> _make(Picked file) async {
    try {
      if (isVideo(file)) return await Media.frame(file.path);
      return await Photos.shrink(await file.read(), 1200);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _caption.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _remove(int i) {
    if (_files.length == 1) return Navigator.pop(context);
    setState(() {
      _files.removeAt(i);
      _at = _at.clamp(0, _files.length - 1);
    });
    _pages.jumpToPage(_at);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: buildTheme(Brightness.dark),
    child: AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          title: Text(widget.to, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: 'Убрать',
              onPressed: () => _remove(_at),
              icon: const Icon(Ic.trash),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pages,
                itemCount: _files.length,
                onPageChanged: (i) => setState(() => _at = i),
                itemBuilder: (context, i) =>
                    _Look(_looks[_files[i]]!, video: isVideo(_files[i])),
              ),
            ),
            if (_files.length > 1)
              SizedBox(
                height: 76,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  itemCount: _files.length,
                  itemBuilder: (context, i) => Semantics(
                    button: true,
                    selected: i == _at,
                    label: 'Снимок ${i + 1} из ${_files.length}',
                    excludeSemantics: true,
                    onTap: () => _pages.jumpToPage(i),
                    child: GestureDetector(
                      onTap: () => _pages.animateToPage(
                        i,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                      ),
                      child: Container(
                        width: 64,
                        margin: const EdgeInsets.only(right: 8),
                        clipBehavior: Clip.antiAlias,
                        foregroundDecoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: i == _at
                              ? Border.all(color: peach, width: 3)
                              : null,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: _Look(
                          _looks[_files[i]]!,
                          video: isVideo(_files[i]),
                          small: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _caption,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(fontSize: 17),
                        decoration: const InputDecoration(
                          hintText: 'Добавить подпись',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      tooltip: 'Отправить',
                      style: IconButton.styleFrom(
                        backgroundColor: cobalt,
                        foregroundColor: Colors.white,
                        fixedSize: const Size.square(54),
                      ),
                      onPressed: () => Navigator.pop(context, (
                        files: _files,
                        caption: _caption.text.trim(),
                      )),
                      icon: const Icon(Ic.send),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Look extends StatelessWidget {
  final Future<Uint8List?> bytes;
  final bool video;
  final bool small;
  const _Look(this.bytes, {required this.video, this.small = false});

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (context, snapshot) => Stack(
      fit: StackFit.expand,
      children: [
        if (snapshot.data case final data?)
          Image.memory(
            data,
            fit: small ? BoxFit.cover : BoxFit.contain,
            cacheWidth: small ? 200 : null,
          )
        else if (snapshot.connectionState != ConnectionState.done)
          const Center(child: CircularProgressIndicator())
        else
          const ColoredBox(color: callNight),
        if (video)
          Icon(
            Ic.playCircle,
            size: small ? 24 : 64,
            color: Colors.white,
            semanticLabel: 'Видео',
          ),
      ],
    ),
  );
}
