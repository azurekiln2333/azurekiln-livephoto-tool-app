import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:livephoto/core/byte_utils.dart';
import 'package:livephoto/core/jpeg_codec.dart';

/// imaging 层测试用的素材构造器。
///
/// 单独放一个文件，是因为这些构造器同时也是「独立实现」的验证基准：
/// EXIF 段是手写的字节，不是用 `package:image` 的 ExifData 生成后再读回来。

/// 生成一张真正可解码的 JPEG（渐变，便于验证旋转/翻转是否真的生效）。
Uint8List photo({int width = 64, int height = 48, int quality = 95}) {
  final img.Image im = img.Image(width: width, height: height, numChannels: 3);
  for (final img.Pixel p in im) {
    p
      ..r = (p.x * 255 ~/ (width - 1))
      ..g = (p.y * 255 ~/ (height - 1))
      ..b = 128;
  }
  return img.encodeJpg(im, quality: quality);
}

/// 手写一段带 IFD0 + ExifIFD 的 EXIF APP1 负载（小端 TIFF）。
Uint8List exifPayload({
  String make = 'TestMake',
  String model = 'TestModel',
  int orientation = 6,
  String dateTimeOriginal = '2026:05:15 23:01:01',
  String serial = 'SN123456',
  String lens = 'TestLens 24-70',
  bool gps = true,
}) {
  final Uint8List makeB = ByteUtils.utf8Encode('$make\u0000');
  final Uint8List modelB = ByteUtils.utf8Encode('$model\u0000');
  final Uint8List dateB = ByteUtils.utf8Encode('$dateTimeOriginal\u0000');
  final Uint8List serialB = ByteUtils.utf8Encode('$serial\u0000');
  final Uint8List lensB = ByteUtils.utf8Encode('$lens\u0000');

  const int ifd0Offset = 8;
  final int ifd0Entries = gps ? 5 : 4;
  const int exifIfdEntries = 3;
  final int ifd0Size = 2 + ifd0Entries * 12 + 4;
  final int exifIfdOffset = ifd0Offset + ifd0Size;
  final int exifIfdSize = 2 + exifIfdEntries * 12 + 4;
  int cursor = exifIfdOffset + exifIfdSize;

  final int makeOff = cursor;
  cursor += makeB.length;
  final int modelOff = cursor;
  cursor += modelB.length;
  final int dateOff = cursor;
  cursor += dateB.length;
  final int serialOff = cursor;
  cursor += serialB.length;
  final int lensOff = cursor;
  cursor += lensB.length;

  final Uint8List tiff = Uint8List(cursor);
  tiff[0] = 0x49;
  tiff[1] = 0x49;
  ByteUtils.writeUint16LE(tiff, 2, 42);
  ByteUtils.writeUint32LE(tiff, 4, ifd0Offset);

  void entry(int at, int tag, int type, int count, int value) {
    ByteUtils.writeUint16LE(tiff, at, tag);
    ByteUtils.writeUint16LE(tiff, at + 2, type);
    ByteUtils.writeUint32LE(tiff, at + 4, count);
    ByteUtils.writeUint32LE(tiff, at + 8, value);
  }

  // IFD0
  ByteUtils.writeUint16LE(tiff, ifd0Offset, ifd0Entries);
  int at = ifd0Offset + 2;
  entry(at, 0x010F, 2, makeB.length, makeOff);
  at += 12;
  entry(at, 0x0110, 2, modelB.length, modelOff);
  at += 12;
  entry(at, 0x0112, 3, 1, orientation);
  at += 12;
  if (gps) {
    // GPSInfoIFD 指针，只要非 0 就代表「有定位信息」
    entry(at, 0x8825, 4, 1, 1);
    at += 12;
  }
  entry(at, 0x8769, 4, 1, exifIfdOffset);
  ByteUtils.writeUint32LE(tiff, ifd0Offset + 2 + ifd0Entries * 12, 0);

  // ExifIFD
  ByteUtils.writeUint16LE(tiff, exifIfdOffset, exifIfdEntries);
  int eat = exifIfdOffset + 2;
  entry(eat, 0x9003, 2, dateB.length, dateOff);
  eat += 12;
  entry(eat, 0xA431, 2, serialB.length, serialOff);
  eat += 12;
  entry(eat, 0xA434, 2, lensB.length, lensOff);
  ByteUtils.writeUint32LE(tiff, exifIfdOffset + 2 + exifIfdEntries * 12, 0);

  tiff.setRange(makeOff, makeOff + makeB.length, makeB);
  tiff.setRange(modelOff, modelOff + modelB.length, modelB);
  tiff.setRange(dateOff, dateOff + dateB.length, dateB);
  tiff.setRange(serialOff, serialOff + serialB.length, serialB);
  tiff.setRange(lensOff, lensOff + lensB.length, lensB);

  return ByteUtils.concat(<List<int>>[ByteUtils.ascii('Exif\u0000\u0000'), tiff]);
}

/// 一张带完整 EXIF 的 JPEG。
Uint8List photoWithExif({
  int orientation = 6,
  bool gps = true,
  int width = 64,
  int height = 48,
}) =>
    JpegCodec.insertApp1(
      photo(width: width, height: height),
      exifPayload(orientation: orientation, gps: gps),
    );

/// 取某点的 RGBA。
({int r, int g, int b, int a}) px(img.Image im, int x, int y) {
  final img.Pixel p = im.getPixel(x, y);
  return (r: p.r.toInt(), g: p.g.toInt(), b: p.b.toInt(), a: p.a.toInt());
}
