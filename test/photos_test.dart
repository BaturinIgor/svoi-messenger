import 'dart:convert';
import 'dart:typed_data';

import 'package:family_messenger/photos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  Uint8List shot({int? turn}) {
    final image = img.Image(width: 24, height: 12);
    if (turn != null) image.exif.imageIfd.orientation = turn;
    image.exif.imageIfd['Make'] = 'СекретныйТелефон';
    image.exif.gpsIfd['GPSLatitudeRef'] = 'N';
    return img.encodeJpg(image);
  }

  test('из фото уходят место и модель телефона, поворот остаётся', () {
    for (final turn in [3, 6, 8]) {
      final clean = Photos.withoutTraces(shot(turn: turn));
      final exif = img.decodeJpgExif(clean)!;
      expect(exif.imageIfd.orientation, turn);
      expect(exif.imageIfd['Make'], isNull);
      expect(exif.gpsIfd.isEmpty, isTrue);
    }
  });

  test('без поворота сведений о снимке не остаётся вовсе', () {
    final clean = Photos.withoutTraces(shot());
    expect(latin1.decode(clean).contains('Exif'), isFalse);
    expect(img.decodeJpg(clean)!.width, 24);
  });

  test('не JPEG и обрывок не меняются', () {
    final png = img.encodePng(img.Image(width: 2, height: 2));
    expect(Photos.withoutTraces(png), same(png));
    final torn = Uint8List.sublistView(shot(turn: 6), 0, 30);
    expect(Photos.withoutTraces(torn), same(torn));
  });
}
