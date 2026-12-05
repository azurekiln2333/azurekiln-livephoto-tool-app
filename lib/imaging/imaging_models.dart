import 'dart:typed_data';

import '../core/models.dart';

/// 图片处理异常。与 `LivePhotoException` 保持同样的结构，便于界面统一展示。
class ImagingException implements Exception {
  const ImagingException(this.message, {this.hint});

  final String message;
  final String? hint;

  @override
  String toString() => message;
}

/// 可输出的图片格式。
enum OutputFormat {
  jpeg('jpg', 'JPEG', true),
  png('png', 'PNG', false),
  webp('webp', 'WebP', true),
  bmp('bmp', 'BMP', false),
  gif('gif', 'GIF', false),
  tiff('tiff', 'TIFF', false);

  const OutputFormat(this.extension, this.label, this.hasQuality);

  final String extension;
  final String label;

  /// 是否支持质量参数（有损格式）。
  final bool hasQuality;

  /// 从扩展名（可带点）推断格式。
  static OutputFormat? fromExtension(String ext) {
    final String e = ext.toLowerCase().replaceAll('.', '');
    for (final OutputFormat f in OutputFormat.values) {
      if (f.extension == e) return f;
    }
    if (e == 'jpeg' || e == 'jpe') return OutputFormat.jpeg;
    if (e == 'tif') return OutputFormat.tiff;
    return null;
  }
}

/// 缩放方式。
enum ResizeMode {
  none('不缩放'),
  longestSide('按长边'),
  width('按宽度'),
  height('按高度'),
  percent('按百分比'),
  exact('指定宽高');

  const ResizeMode(this.label);

  final String label;
}

/// 裁剪方式。默认都是「居中裁剪」，不需要拖拽选框。
enum CropMode {
  none('不裁剪'),
  square('正方形 1:1'),
  ratio4x3('横向 4:3'),
  ratio3x4('纵向 3:4'),
  ratio16x9('宽屏 16:9'),
  ratio9x16('竖屏 9:16'),
  custom('自定义区域');

  const CropMode(this.label);

  final String label;

  /// 目标宽高比；`none` 与 `custom` 返回 null。
  double? get aspect => switch (this) {
        CropMode.square => 1,
        CropMode.ratio4x3 => 4 / 3,
        CropMode.ratio3x4 => 3 / 4,
        CropMode.ratio16x9 => 16 / 9,
        CropMode.ratio9x16 => 9 / 16,
        _ => null,
      };
}

/// 几何变换参数：缩放 + 裁剪 + 旋转 + 翻转，一次完成。
class TransformSpec {
  const TransformSpec({
    this.resizeMode = ResizeMode.none,
    this.resizeValue = 1920,
    this.percent = 50,
    this.exactWidth = 1080,
    this.exactHeight = 1080,
    this.allowUpscale = false,
    this.rotateDegrees = 0,
    this.flipHorizontal = false,
    this.flipVertical = false,
    this.cropMode = CropMode.none,
    this.cropX = 0,
    this.cropY = 0,
    this.cropWidth = 0,
    this.cropHeight = 0,
    this.format = OutputFormat.jpeg,
    this.quality = 92,
    this.keepExif = false,
  });

  final ResizeMode resizeMode;
  final int resizeValue;
  final double percent;
  final int exactWidth;
  final int exactHeight;

  /// 是否允许放大。默认关闭，避免把图片糊成大图。
  final bool allowUpscale;

  /// 顺时针旋转角度，支持 0 / 90 / 180 / 270。
  final int rotateDegrees;
  final bool flipHorizontal;
  final bool flipVertical;

  final CropMode cropMode;
  final int cropX;
  final int cropY;
  final int cropWidth;
  final int cropHeight;

  final OutputFormat format;
  final int quality;

  /// 变换后是否保留原图 EXIF。
  ///
  /// 默认 **false**：几何变换会让 EXIF 里的尺寸、方向标记全部过期，
  /// 留着反而会让部分看图软件显示错乱；而且缩放后的照片往往是拿去分享的，
  /// 顺手丢掉 GPS 更安全。需要保留元数据就用「EXIF」工具单独处理。
  final bool keepExif;

  bool get hasGeometryChange =>
      resizeMode != ResizeMode.none ||
      cropMode != CropMode.none ||
      rotateDegrees % 360 != 0 ||
      flipHorizontal ||
      flipVertical;
}

/// 压缩 / 格式转换参数。
class ConvertSpec {
  const ConvertSpec({
    this.format = OutputFormat.jpeg,
    this.quality = 85,
    this.stripExif = false,
  });

  final OutputFormat format;
  final int quality;

  /// 转码时是否顺带丢掉 EXIF（含 GPS）。
  final bool stripExif;
}

/// 水印类型。
enum WatermarkKind {
  text('文字水印'),
  image('图片水印');

  const WatermarkKind(this.label);

  final String label;
}

/// 水印位置。
enum WatermarkPosition {
  topLeft('左上'),
  topRight('右上'),
  bottomLeft('左下'),
  bottomRight('右下'),
  center('居中');

  const WatermarkPosition(this.label);

  final String label;
}

/// 水印参数。
class WatermarkSpec {
  const WatermarkSpec({
    this.kind = WatermarkKind.text,
    this.text = '',
    this.imageBytes,
    this.position = WatermarkPosition.bottomRight,
    this.scale = 0.055,
    this.opacity = 0.8,
    this.margin = 0.035,
    this.colorValue = 0xFFFFFFFF,
    this.tile = false,
    this.format = OutputFormat.jpeg,
    this.quality = 92,
  });

  final WatermarkKind kind;
  final String text;

  /// 图片水印的源数据（PNG 带透明通道效果最好）。
  final Uint8List? imageBytes;

  final WatermarkPosition position;

  /// 尺寸比例：相对图片**短边**的占比。
  final double scale;

  /// 不透明度 0–1。
  final double opacity;

  /// 边距比例：相对图片短边。
  final double margin;

  /// 文字颜色（ARGB）。
  final int colorValue;

  /// 是否平铺铺满整张图。
  final bool tile;

  final OutputFormat format;
  final int quality;
}

/// EXIF 清理参数。
class ExifCleanSpec {
  const ExifCleanSpec({this.keepOrientation = true});

  /// 保留方向标记。清掉 EXIF 后部分看图软件会忘记旋转，
  /// 保留这一项可以在不泄露隐私的前提下维持显示方向。
  final bool keepOrientation;
}

/// 处理结果。
class ImagingResult {
  const ImagingResult({
    required this.bytes,
    required this.outputName,
    required this.width,
    required this.height,
    required this.format,
    required this.inputSize,
    this.notes = const <String>[],
  });

  final Uint8List bytes;
  final String outputName;
  final int width;
  final int height;
  final OutputFormat format;
  final int inputSize;
  final List<String> notes;

  int get size => bytes.length;

  /// 输出 / 输入 体积比。小于 1 表示变小了。
  double get sizeRatio => inputSize <= 0 ? 1 : size / inputSize;
}

/// 一张图片的概况。
class ImageMeta {
  const ImageMeta({
    required this.formatLabel,
    required this.width,
    required this.height,
    required this.size,
    required this.hasExif,
    this.exif,
    this.exifBytes = 0,
  });

  final String formatLabel;
  final int width;
  final int height;
  final int size;
  final bool hasExif;
  final ExifSummary? exif;

  /// EXIF 段占用的字节数。
  final int exifBytes;
}
