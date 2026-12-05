import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'imaging_models.dart';

/// 图片格式嗅探 + 编解码分派。
///
/// 真正的编解码交给 `package:image`（纯 Dart，无 FFI，鸿蒙可用）；
/// 这一层只做三件事：按文件头认出格式、把库的异常包装成 [ImagingException]、
/// 在编码前把不兼容的像素形态（透明通道、调色板）归一化。
class ImageCodec {
  const ImageCodec._();

  /// 从文件头（魔数）判断格式，不依赖扩展名。
  static String sniffFormat(Uint8List d) {
    if (d.length < 4) return '未知';
    if (d[0] == 0xFF && d[1] == 0xD8 && d[2] == 0xFF) return 'JPEG';
    if (d[0] == 0x89 && d[1] == 0x50 && d[2] == 0x4E && d[3] == 0x47) return 'PNG';
    if (d[0] == 0x47 && d[1] == 0x49 && d[2] == 0x46 && d[3] == 0x38) return 'GIF';
    if (d[0] == 0x42 && d[1] == 0x4D) return 'BMP';
    if ((d[0] == 0x49 && d[1] == 0x49 && d[2] == 0x2A) ||
        (d[0] == 0x4D && d[1] == 0x4D && d[2] == 0x00)) {
      return 'TIFF';
    }
    if (d.length >= 12 &&
        d[0] == 0x52 && // R
        d[1] == 0x49 && // I
        d[2] == 0x46 && // F
        d[3] == 0x46 && // F
        d[8] == 0x57 && // W
        d[9] == 0x45 && // E
        d[10] == 0x42 && // B
        d[11] == 0x50) {
      return 'WebP';
    }
    return '未知';
  }

  /// 嗅探出可输出的格式；不是常见静态图格式时返回 null。
  static OutputFormat? sniffOutputFormat(Uint8List d) => switch (sniffFormat(d)) {
        'JPEG' => OutputFormat.jpeg,
        'PNG' => OutputFormat.png,
        'WebP' => OutputFormat.webp,
        'GIF' => OutputFormat.gif,
        'BMP' => OutputFormat.bmp,
        'TIFF' => OutputFormat.tiff,
        _ => null,
      };

  /// 解码为可编辑的位图。
  static img.Image decode(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const ImagingException('文件是空的', hint: '换一张图片再试。');
    }
    img.Image? decoded;
    try {
      decoded = img.decodeImage(bytes);
    } catch (e) {
      throw ImagingException('解码失败：$e', hint: '文件可能已损坏，或者不是完整的图片。');
    }
    if (decoded == null) {
      throw ImagingException(
        '认不出这个格式（${sniffFormat(bytes)}）',
        hint: '目前支持 JPEG / PNG / WebP / GIF / BMP / TIFF。',
      );
    }
    return decoded;
  }

  /// 按目标格式编码。
  ///
  /// JPEG 走质量参数：`quality >= 90` 用 4:4:4 色度采样（细节更好），
  /// 低于 90 用 4:2:0（体积更小，这也是相机与社交平台的默认做法）。
  static Uint8List encode(
    img.Image image,
    OutputFormat format, {
    int quality = 92,
  }) {
    final int q = quality.clamp(1, 100);
    final img.Image work = _normalizeFor(image, format);
    switch (format) {
      case OutputFormat.jpeg:
        return img.encodeJpg(
          work,
          quality: q,
          chroma: q >= 90 ? img.JpegChroma.yuv444 : img.JpegChroma.yuv420,
        );
      case OutputFormat.png:
        return img.encodePng(work);
      case OutputFormat.webp:
        // 默认是 lossless，有损必须显式关掉
        return img.encodeWebP(work, lossless: false, quality: q);
      case OutputFormat.gif:
        return img.encodeGif(work, singleFrame: true);
      case OutputFormat.bmp:
        return img.encodeBmp(work);
      case OutputFormat.tiff:
        return img.encodeTiff(work, singleFrame: true);
    }
  }

  /// 把多帧动图压成首帧。
  ///
  /// 各处理工具都是「单张图片进、单张图片出」，GIF 动图如果原样带进来，
  /// 后续裁剪/水印只作用在第一帧、输出却是多帧，结果会自相矛盾。
  static img.Image flattenFrames(img.Image image) {
    if (image.numFrames <= 1) return image;
    final img.Image first = image.frames.first;
    return img.Image.from(first);
  }

  /// 取 RGBA 字节（直通 alpha，非预乘），供 Flutter 预览直接贴图。
  static Uint8List toRgba(img.Image image) {
    final img.Image rgba = image.numChannels == 4
        ? image
        : image.convert(numChannels: 4);
    return rgba.getBytes(order: img.ChannelOrder.rgba);
  }

  /// 编码前的形态归一化：
  /// - 有透明通道的图存 JPEG 时，先压到白底，否则透明区会变成黑块；
  /// - 有调色板的图先展开成真彩，避免各种变换在索引色上退化。
  static img.Image _normalizeFor(img.Image image, OutputFormat format) {
    img.Image work = image;
    if (work.hasPalette) {
      work = work.convert(numChannels: work.hasAlpha ? 4 : 3);
    }
    if (format == OutputFormat.jpeg && work.hasAlpha) {
      final img.Image bg = img.Image(
        width: work.width,
        height: work.height,
        numChannels: 3,
      );
      img.fill(bg, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(bg, work);
      work = bg;
    }
    return work;
  }
}
