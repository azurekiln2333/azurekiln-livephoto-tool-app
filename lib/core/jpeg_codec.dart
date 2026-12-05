import 'dart:typed_data';

import 'byte_utils.dart';
import 'models.dart';

/// 一个 JPEG 段（marker + 长度 + 负载）。
class JpegSegment {
  const JpegSegment({
    required this.marker,
    required this.offset,
    required this.length,
    required this.payloadOffset,
    required this.payloadLength,
  });

  /// 段标记，例如 0xE1 表示 APP1。
  final int marker;

  /// 段起始（0xFF 的位置）。
  final int offset;

  /// 段总长度（含 2 字节标记与 2 字节长度字段）。
  final int length;

  final int payloadOffset;
  final int payloadLength;

  String get markerName {
    if (marker == 0xE0) return 'APP0';
    if (marker >= 0xE1 && marker <= 0xEF) return 'APP${marker - 0xE0}';
    if (marker == 0xFE) return 'COM';
    if (marker == 0xDB) return 'DQT';
    if (marker == 0xC4) return 'DHT';
    if (marker == 0xC0) return 'SOF0';
    if (marker == 0xC2) return 'SOF2';
    if (marker == 0xDA) return 'SOS';
    if (marker == 0xD9) return 'EOI';
    if (marker == 0xD8) return 'SOI';
    return '0x${marker.toRadixString(16).toUpperCase().padLeft(2, '0')}';
  }
}

/// JPEG 结构工具：段遍历、EOI 定位、APP1 XMP 增删、EXIF 读取。
///
/// 全部为纯 Dart 实现，不依赖任何图像库，因此可以在鸿蒙、桌面、Web 上一致工作。
class JpegCodec {
  const JpegCodec._();

  static const List<int> soi = <int>[0xFF, 0xD8];
  static const List<int> eoi = <int>[0xFF, 0xD9];
  static const List<int> xmpIdentifier = <int>[
    0x68, 0x74, 0x74, 0x70, 0x3A, 0x2F, 0x2F, 0x6E, 0x73, 0x2E, 0x61, //
    0x64, 0x6F, 0x62, 0x65, 0x2E, 0x63, 0x6F, 0x6D, 0x2F, 0x78, 0x61,
    0x70, 0x2F, 0x31, 0x2E, 0x30, 0x2F, 0x00,
  ];
  static const List<int> exifIdentifier = <int>[
    0x45, 0x78, 0x69, 0x66, 0x00, 0x00,
  ];

  static bool isJpeg(Uint8List d) =>
      d.length >= 2 && d[0] == 0xFF && d[1] == 0xD8;

  /// 定位真正的 JPEG 结束位置（EOI 之后一位）。
  ///
  /// JPEG 熵编码数据中的 0xFF 必须后跟 0x00 做字节填充，因此 `FF D9` 不会
  /// 出现在扫描数据内部；取最后一个 `FF D9` 即为 EOI。
  static int findImageEnd(Uint8List d, {int? limit}) {
    final int end = limit ?? d.length;
    final int idx = ByteUtils.lastIndexOf(d, eoi, end - 2);
    return idx < 0 ? -1 : idx + 2;
  }

  /// 遍历 SOI 之后的 JPEG 段，直到 SOS / EOI 为止。
  ///
  /// 返回值中不包含 SOS 之后的熵编码数据。若文件在 SOI 之后即出现非 0xFF
  /// 字节，说明存在 EOI 之后的附加数据，此时停止遍历。
  static List<JpegSegment> scanSegments(Uint8List d, {int? limit}) {
    final int end = limit ?? d.length;
    final List<JpegSegment> segments = <JpegSegment>[];
    if (!isJpeg(d)) return segments;

    int pos = 2;
    while (pos + 1 < end) {
      if (d[pos] != 0xFF) break;
      // 允许 0xFF 填充字节
      int markerPos = pos;
      while (markerPos < end && d[markerPos] == 0xFF) {
        markerPos++;
      }
      if (markerPos >= end) break;
      final int marker = d[markerPos];
      final int segStart = markerPos - 1;

      if (marker == 0x00) break;
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        pos = markerPos + 1;
        continue;
      }
      if (marker == 0xD9) {
        segments.add(JpegSegment(
          marker: marker,
          offset: segStart,
          length: 2,
          payloadOffset: markerPos + 1,
          payloadLength: 0,
        ));
        break;
      }
      if (marker == 0xDA) {
        segments.add(JpegSegment(
          marker: marker,
          offset: segStart,
          length: 2,
          payloadOffset: markerPos + 1,
          payloadLength: 0,
        ));
        break;
      }
      if (markerPos + 3 >= end) break;
      final int len = ByteUtils.readUint16BE(d, markerPos + 1);
      if (len < 2 || markerPos + 1 + len > end) break;
      segments.add(JpegSegment(
        marker: marker,
        offset: segStart,
        length: len + 2,
        payloadOffset: markerPos + 3,
        payloadLength: len - 2,
      ));
      pos = markerPos + 1 + len;
    }
    return segments;
  }

  /// 找到内嵌的 XMP 段。
  static JpegSegment? findXmpSegment(Uint8List d, {int? limit}) {
    for (final JpegSegment s in scanSegments(d, limit: limit)) {
      if (s.marker != 0xE1) continue;
      if (s.payloadLength < xmpIdentifier.length) continue;
      bool hit = true;
      for (int i = 0; i < xmpIdentifier.length; i++) {
        if (d[s.payloadOffset + i] != xmpIdentifier[i]) {
          hit = false;
          break;
        }
      }
      if (hit) return s;
    }
    return null;
  }

  /// 读取 XMP 文本。
  static String? readXmp(Uint8List d, {int? limit}) {
    final JpegSegment? s = findXmpSegment(d, limit: limit);
    if (s == null) return null;
    return ByteUtils.utf8Decode(
      d,
      s.payloadOffset + xmpIdentifier.length,
      s.payloadOffset + s.payloadLength,
    );
  }

  /// 该段是否是 XMP APP1（负载以 `http://ns.adobe.com/xap/1.0/\0` 开头）。
  static bool isXmpSegment(Uint8List d, JpegSegment s) =>
      s.marker == 0xE1 &&
      s.payloadLength >= xmpIdentifier.length &&
      _startsWith(d, s.payloadOffset, xmpIdentifier);

  /// 移除所有 APP1 XMP 段，返回新的字节。
  static Uint8List stripXmp(Uint8List d, {int? limit}) =>
      _stripSegments(d, limit: limit, predicate: isXmpSegment);

  /// 判断某个 APP1 段是否为 EXIF 段（以 `Exif\0\0` 开头）。
  static bool isExifSegment(Uint8List d, JpegSegment s) =>
      s.marker == 0xE1 &&
      s.payloadLength >= exifIdentifier.length &&
      _startsWith(d, s.payloadOffset, exifIdentifier);

  /// 移除所有 EXIF 段，其余字节原样保留。
  ///
  /// 这是**字节级**操作、不重新编码，所以画质零损失；
  /// 移除后 GPS、机身序列号、拍摄时间等隐私字段一并消失。
  static Uint8List stripExif(Uint8List d, {int? limit}) =>
      _stripSegments(d, limit: limit, predicate: isExifSegment);

  /// 同时移除 EXIF 与 XMP（XMP 里同样可能带 GPS 与编辑历史）。
  static Uint8List stripMetadata(Uint8List d, {int? limit}) => _stripSegments(
        d,
        limit: limit,
        predicate: (Uint8List b, JpegSegment s) =>
            isExifSegment(b, s) || isXmpSegment(b, s),
      );

  /// 统计 EXIF 段占用的总字节数（含 marker 与长度字段）。
  static int exifBytes(Uint8List d, {int? limit}) {
    final int end = limit ?? d.length;
    int total = 0;
    for (final JpegSegment s in scanSegments(d, limit: end)) {
      if (isExifSegment(d, s)) total += s.length;
    }
    return total;
  }

  /// 读取方向标记（1–8），读不到返回 null。
  static int? readOrientation(Uint8List d, {int? limit}) =>
      readExif(d, limit: limit)?.orientation;

  /// 构造一个「只含方向标记」的最小 EXIF APP1 负载（含 `Exif\0\0` 头）。
  ///
  /// 用于「清理 EXIF 但保留方向」：把 GPS、序列号、拍摄时间等隐私字段全部
  /// 丢掉，只留下 Orientation 一个标签，避免部分看图软件因为丢了方向而把
  /// 竖拍照片横过来显示。
  ///
  /// 结构（小端 TIFF，共 32 字节）：
  /// ```
  /// 00  Exif\0\0           6 字节
  /// 06  II 2A 00 08 00 00 00  TIFF 头 + IFD0 偏移
  /// 0E  01 00                IFD0 条目数 = 1
  /// 10  12 01 03 00 01 00 00 00  Orientation / SHORT / count 1
  /// 18  <orientation> 00 00  值（左侧 2 字节有效）
  /// 1C  00 00 00 00          下一个 IFD 偏移 = 0
  /// ```
  static Uint8List buildOrientationOnlyExif(int orientation) {
    final Uint8List out = Uint8List(32);
    out[0] = 0x45; // E
    out[1] = 0x78; // x
    out[2] = 0x69; // i
    out[3] = 0x66; // f
    out[4] = 0x00;
    out[5] = 0x00;
    out[6] = 0x49; // I
    out[7] = 0x49; // I  → 小端
    ByteUtils.writeUint16LE(out, 8, 42);
    ByteUtils.writeUint32LE(out, 10, 8); // IFD0 位于 TIFF 头之后
    ByteUtils.writeUint16LE(out, 14, 1); // 条目数
    ByteUtils.writeUint16LE(out, 16, 0x0112); // Orientation
    ByteUtils.writeUint16LE(out, 18, 3); // SHORT
    ByteUtils.writeUint32LE(out, 20, 1); // count
    ByteUtils.writeUint16LE(out, 24, orientation & 0xFFFF);
    ByteUtils.writeUint32LE(out, 28, 0); // 无后续 IFD
    return out;
  }

  /// 清掉全部元数据，可选只保留方向标记。
  ///
  /// 全程字节级操作，不重新编码，因此**画质与文件结构零损失**。
  static Uint8List cleanMetadata(
    Uint8List d, {
    bool keepOrientation = true,
    int? limit,
  }) {
    final int? orientation = keepOrientation ? readOrientation(d, limit: limit) : null;
    final Uint8List stripped = stripMetadata(d, limit: limit);
    if (orientation == null || orientation == 1) return stripped;
    return insertApp1(stripped, buildOrientationOnlyExif(orientation));
  }

  /// 按谓词移除若干段，返回新的字节序列。
  static Uint8List _stripSegments(
    Uint8List d, {
    int? limit,
    required bool Function(Uint8List, JpegSegment) predicate,
  }) {
    final int end = limit ?? d.length;
    final List<JpegSegment> hits = scanSegments(d, limit: end)
        .where((JpegSegment s) => predicate(d, s))
        .toList();
    if (hits.isEmpty) return d;

    final BytesBuilder bb = BytesBuilder(copy: false);
    int cursor = 0;
    for (final JpegSegment s in hits) {
      if (s.offset < cursor) continue;
      bb.add(ByteUtils.view(d, cursor, s.offset));
      cursor = s.offset + s.length;
    }
    bb.add(ByteUtils.view(d, cursor, end));
    return bb.takeBytes();
  }

  static bool _startsWith(Uint8List d, int offset, List<int> pattern) {
    if (offset + pattern.length > d.length) return false;
    for (int i = 0; i < pattern.length; i++) {
      if (d[offset + i] != pattern[i]) return false;
    }
    return true;
  }

  /// 把一段 APP1 负载（不含长度字段）插入到 SOI 之后。
  static Uint8List insertApp1(Uint8List d, Uint8List payload) {
    final int total = payload.length + 2;
    if (total > 0xFFFF) {
      throw LivePhotoException('XMP 段过大（$total 字节），超过 JPEG APP1 的 64KB 上限');
    }
    final Uint8List header = Uint8List(4);
    header[0] = 0xFF;
    header[1] = 0xE1;
    header[2] = (total >> 8) & 0xFF;
    header[3] = total & 0xFF;
    return ByteUtils.concat(<List<int>>[
      soi,
      header,
      payload,
      ByteUtils.view(d, 2),
    ]);
  }

  /// 解析 EXIF（APP1 / Exif\0\0）。
  static ExifSummary? readExif(Uint8List d, {int? limit}) {
    for (final JpegSegment s in scanSegments(d, limit: limit)) {
      if (s.marker != 0xE1) continue;
      if (s.payloadLength < 8) continue;
      if (!_startsWith(d, s.payloadOffset, exifIdentifier)) continue;
      try {
        return _parseTiff(
          d,
          s.payloadOffset + exifIdentifier.length,
          s.payloadOffset + s.payloadLength,
        );
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static ExifSummary? _parseTiff(Uint8List d, int tiffStart, int tiffEnd) {
    if (tiffStart + 8 > tiffEnd) return null;
    final int b0 = d[tiffStart];
    final int b1 = d[tiffStart + 1];
    final bool little = b0 == 0x49 && b1 == 0x49;
    if (!little && !(b0 == 0x4D && b1 == 0x4D)) return null;

    int u16(int o) =>
        little ? ByteUtils.readUint16LE(d, o) : ByteUtils.readUint16BE(d, o);
    int u32(int o) =>
        little ? ByteUtils.readUint32LE(d, o) : ByteUtils.readUint32BE(d, o);

    final int ifd0 = tiffStart + u32(tiffStart + 4);
    if (ifd0 + 2 > tiffEnd) return null;

    String? make;
    String? model;
    int? orientation;
    int? width;
    int? height;
    DateTime? dateTime;
    DateTime? dateTimeOriginal;
    String? serialNumber;
    String? lensModel;
    bool hasGps = false;
    int exifIfdOffset = 0;

    void walk(int ifd, void Function(int tag, int type, int count, int valueOffset) onEntry) {
      if (ifd + 2 > tiffEnd) return;
      final int count = u16(ifd);
      for (int i = 0; i < count; i++) {
        final int entry = ifd + 2 + i * 12;
        if (entry + 12 > tiffEnd) break;
        final int tag = u16(entry);
        final int type = u16(entry + 2);
        final int n = u32(entry + 4);
        onEntry(tag, type, n, entry + 8);
      }
    }

    String? ascii(int type, int count, int valueOffset) {
      if (type != 2 || count <= 0 || count > 256) return null;
      final int start = count > 4 ? tiffStart + u32(valueOffset) : valueOffset;
      if (start + count > tiffEnd) return null;
      return ByteUtils.readFixedAscii(d, start, count);
    }

    DateTime? dateTimeAt(int type, int count, int valueOffset) {
      final String? raw = ascii(type, count, valueOffset);
      if (raw == null) return null;
      final String s = raw.trim();
      // EXIF 的时间格式是 "YYYY:MM:DD HH:MM:SS"，与 ISO 8601 不同，需要先归一化
      if (s.length < 19) return null;
      final String datePart = s.substring(0, 10).replaceAll(':', '-');
      final String timePart = s.substring(11, 19);
      return DateTime.tryParse('${datePart}T$timePart');
    }

    walk(ifd0, (int tag, int type, int count, int valueOffset) {
      switch (tag) {
        case 0x010F:
          make = ascii(type, count, valueOffset);
        case 0x0110:
          model = ascii(type, count, valueOffset);
        case 0x0112:
          orientation = u16(valueOffset);
        case 0x0132:
          dateTime = dateTimeAt(type, count, valueOffset);
        case 0x8769:
          exifIfdOffset = u32(valueOffset);
        case 0x8825:
          // GPSInfoIFD 指针：只要存在就说明这张图带定位信息
          hasGps = true;
        case 0xA002:
          width = type == 4 ? u32(valueOffset) : u16(valueOffset);
        case 0xA003:
          height = type == 4 ? u32(valueOffset) : u16(valueOffset);
      }
    });

    if (exifIfdOffset > 0) {
      final int exifIfd = tiffStart + exifIfdOffset;
      walk(exifIfd, (int tag, int type, int count, int valueOffset) {
        switch (tag) {
          case 0x9003:
            dateTimeOriginal = dateTimeAt(type, count, valueOffset);
          case 0x9004:
            dateTimeOriginal ??= dateTimeAt(type, count, valueOffset);
          case 0xA002:
            width ??= type == 4 ? u32(valueOffset) : u16(valueOffset);
          case 0xA003:
            height ??= type == 4 ? u32(valueOffset) : u16(valueOffset);
          case 0xA431:
            serialNumber = ascii(type, count, valueOffset);
          case 0xA434:
            lensModel = ascii(type, count, valueOffset);
        }
      });
    }

    final ExifSummary summary = ExifSummary(
      dateTimeOriginal: dateTimeOriginal,
      dateTime: dateTime,
      make: make,
      model: model,
      imageWidth: width,
      imageHeight: height,
      orientation: orientation,
      hasGps: hasGps,
      serialNumber: serialNumber,
      lensModel: lensModel,
    );
    return summary.isEmpty ? null : summary;
  }
}
