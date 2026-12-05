import 'dart:typed_data';

import 'byte_utils.dart';

/// 鸿蒙 / 华为原生动态照片容器的尾部元数据。
///
/// 真实设备（HarmonyOS 2 / 4 / 6）导出的单文件结构为：
///
/// ```text
/// [ JPEG 图像数据 ][ EOI 之后的填充与 ctrace/DfxData 附加数据 ][ MP4 视频 ][ 40 字节 trailer ]
/// ```
///
/// 40 字节 trailer 由两个定长 20 字节 ASCII 字段组成：
///
/// ```text
/// 偏移 0  : 采集标识，例如 "-------/671:503"、"963:506"，右侧空格补齐
/// 偏移 20 : "LIVE_" + MP4 字节数的十进制文本，右侧空格补齐
/// ```
///
/// 系统相册正是靠这段 `LIVE_<size>` 反推视频长度（`图片长度 = 文件长度 - 视频长度 - 40`），
/// 因此只要字节结构一致，合成出来的单文件就能被识别为动态照片。
class HuaweiTrailer {
  const HuaweiTrailer({required this.captureId, required this.videoSize});

  static const int byteLength = 40;
  static const int fieldLength = 20;
  static const String livePrefix = 'LIVE_';

  /// 采集标识的兜底默认值，格式参考真实设备的 `<序号>:<帧号>`。
  static const String defaultCaptureId = '-------/0:0';

  final String captureId;
  final int videoSize;

  Uint8List encode() => ByteUtils.concat(<List<int>>[
        ByteUtils.fixedAscii(captureId, fieldLength),
        ByteUtils.fixedAscii('$livePrefix$videoSize', fieldLength),
      ]);

  /// 从整个文件字节里解析 trailer。
  ///
  /// 解析规则与参考实现保持一致：只检查文件末尾 100 字节，找到最后一个
  /// `LIVE_` 标记后取其后紧跟的十进制数字作为视频长度。
  static HuaweiTrailer? decode(Uint8List fileBytes) {
    if (fileBytes.length < 100) return null;
    final int tailStart = fileBytes.length - 100;
    final int idx = ByteUtils.lastIndexOf(
      fileBytes,
      ByteUtils.ascii(livePrefix),
      fileBytes.length - livePrefix.length,
    );
    if (idx < tailStart) return null;

    int end = idx + livePrefix.length;
    while (end < fileBytes.length && _isDigit(fileBytes[end])) {
      end++;
    }
    if (end == idx + livePrefix.length) return null;
    final int? videoSize =
        int.tryParse(ByteUtils.readFixedAscii(fileBytes, idx + livePrefix.length, end - idx - livePrefix.length));
    if (videoSize == null || videoSize <= 0) return null;

    // trailer 位于文件末尾，采集标识是它前面 20 字节
    final int trailerStart = fileBytes.length - byteLength;
    final String captureId = trailerStart >= 0
        ? ByteUtils.readFixedAscii(fileBytes, trailerStart, fieldLength)
        : '';

    return HuaweiTrailer(captureId: captureId, videoSize: videoSize);
  }

  static bool _isDigit(int b) => b >= 0x30 && b <= 0x39;

  /// 只读取 trailer 中的视频长度，用于快速探测（不解析标识）。
  static int? peekVideoSize(Uint8List fileBytes) => decode(fileBytes)?.videoSize;

  static bool looksLikeTrailer(Uint8List fileBytes) => decode(fileBytes) != null;
}

/// Google Motion Photo / MicroVideo 的 XMP 元数据读写。
///
/// 现代格式（GCamera:MotionPhoto + Container:Directory）用
/// `Item:Semantic="MotionPhoto"` 的资源项声明视频，`Item:Length` 为视频字节数；
/// 早期格式用 `GCamera:MicroVideoOffset` 声明视频长度。两者都是把 MP4
/// 直接追加在 JPEG 之后。
class MotionPhotoXmp {
  const MotionPhotoXmp._();

  static const String namespaceIdentifier = 'http://ns.adobe.com/xap/1.0/';

  static const List<int> app1Identifier = <int>[
    0x68, 0x74, 0x74, 0x70, 0x3A, 0x2F, 0x2F, 0x6E, 0x73, 0x2E, 0x61, //
    0x64, 0x6F, 0x62, 0x65, 0x2E, 0x63, 0x6F, 0x6D, 0x2F, 0x78, 0x61,
    0x70, 0x2F, 0x31, 0x2E, 0x30, 0x2F, 0x00,
  ];

  /// 生成 XMP 文本。
  static String buildXml(int videoSize, {String presentationTimestampUs = '-1'}) {
    return '<x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 5.1.0-jc003">\n'
        '  <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
        '    <rdf:Description rdf:about=""\n'
        '        xmlns:GCamera="http://ns.google.com/photos/1.0/camera/"\n'
        '        xmlns:Container="http://ns.google.com/photos/1.0/container/"\n'
        '        xmlns:Item="http://ns.google.com/photos/1.0/container/item/"\n'
        '      GCamera:MotionPhoto="1"\n'
        '      GCamera:MotionPhotoVersion="1"\n'
        '      GCamera:MotionPhotoPresentationTimestampUs="$presentationTimestampUs">\n'
        '      <Container:Directory>\n'
        '        <rdf:Seq>\n'
        '          <rdf:li rdf:parseType="Resource">\n'
        '            <Container:Item\n'
        '              Item:Mime="image/jpeg"\n'
        '              Item:Semantic="Primary"\n'
        '              Item:Length="0"\n'
        '              Item:Padding="0"/>\n'
        '          </rdf:li>\n'
        '          <rdf:li rdf:parseType="Resource">\n'
        '            <Container:Item\n'
        '              Item:Mime="video/mp4"\n'
        '              Item:Semantic="MotionPhoto"\n'
        '              Item:Length="$videoSize"\n'
        '              Item:Padding="0"/>\n'
        '          </rdf:li>\n'
        '        </rdf:Seq>\n'
        '      </Container:Directory>\n'
        '    </rdf:Description>\n'
        '  </rdf:RDF>\n'
        '</x:xmpmeta>';
  }

  /// 生成可直接插入 JPEG 的 APP1 负载（含命名空间标识与结尾 NUL）。
  static Uint8List buildApp1Payload(int videoSize) => ByteUtils.concat(<List<int>>[
        app1Identifier,
        ByteUtils.utf8Encode(buildXml(videoSize)),
      ]);

  static bool declaresMotionPhoto(String xmp) =>
      RegExp(r'GCamera:MotionPhoto\s*=\s*"1"').hasMatch(xmp);

  static bool declaresMicroVideo(String xmp) =>
      RegExp(r'GCamera:MicroVideo\s*=\s*"1"').hasMatch(xmp);

  /// 从 XMP 文本解析视频长度。
  static int? parseVideoLength(String xmp) {
    // 现代格式：取 Semantic="MotionPhoto" 的那个 Container:Item 的 Length
    final RegExp itemPattern = RegExp(r'<Container:Item\b[^>]*>', multiLine: true);
    for (final RegExpMatch m in itemPattern.allMatches(xmp)) {
      final String block = m.group(0)!;
      if (!block.contains('MotionPhoto')) continue;
      final RegExpMatch? len =
          RegExp(r'Item:Length\s*=\s*"(\d+)"').firstMatch(block);
      if (len != null) return int.tryParse(len.group(1)!);
    }
    // 早期格式
    final RegExpMatch? micro =
        RegExp(r'GCamera:MicroVideoOffset\s*=\s*"(\d+)"').firstMatch(xmp);
    if (micro != null) return int.tryParse(micro.group(1)!);
    return null;
  }

  /// 判断 XMP 是否声明了动态照片（任一格式）。
  static bool describesLivePhoto(String xmp) =>
      declaresMotionPhoto(xmp) ||
      declaresMicroVideo(xmp) ||
      RegExp(r'GCamera:MicroVideoOffset\s*=\s*"\d+"').hasMatch(xmp);
}
