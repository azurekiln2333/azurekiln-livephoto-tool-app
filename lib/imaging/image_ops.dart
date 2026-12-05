import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/byte_utils.dart';
import '../core/jpeg_codec.dart';
import 'image_codec.dart';
import 'imaging_models.dart';
import 'isolate_runner.dart';

/// 几何与编码类操作：格式转换、缩放、裁剪、旋转、翻转。
///
/// 处理顺序固定为 **EXIF 方向校正 → 旋转 → 翻转 → 裁剪 → 缩放**。
/// 先烘焙方向是为了让后面的尺寸计算都建立在「用户看到的那张图」上；
/// 裁剪放在缩放之前，可以让「裁成 16:9 再压到 1920」这类组合一次到位。
class ImageOps {
  const ImageOps._();

  /// 计算缩放后的目标尺寸。不修改任何像素，便于单独测试。
  static ({int width, int height}) targetSize(
    int width,
    int height,
    TransformSpec spec,
  ) {
    switch (spec.resizeMode) {
      case ResizeMode.none:
        return (width: width, height: height);
      case ResizeMode.longestSide:
        final int longest = math.max(width, height);
        if (longest <= 0) return (width: width, height: height);
        return _scaled(width, height, spec.resizeValue / longest);
      case ResizeMode.width:
        if (width <= 0) return (width: width, height: height);
        return _scaled(width, height, spec.resizeValue / width);
      case ResizeMode.height:
        if (height <= 0) return (width: width, height: height);
        return _scaled(width, height, spec.resizeValue / height);
      case ResizeMode.percent:
        return _scaled(width, height, spec.percent / 100);
      case ResizeMode.exact:
        return (
          width: math.max(1, spec.exactWidth),
          height: math.max(1, spec.exactHeight),
        );
    }
  }

  /// 计算居中裁剪矩形（`CropMode.custom` 用显式坐标，其余按比例居中）。
  static ({int x, int y, int width, int height}) cropRect(
    int width,
    int height,
    TransformSpec spec,
  ) {
    if (spec.cropMode == CropMode.none) {
      return (x: 0, y: 0, width: width, height: height);
    }
    if (spec.cropMode == CropMode.custom) {
      final int cw = spec.cropWidth.clamp(1, width);
      final int ch = spec.cropHeight.clamp(1, height);
      return (
        x: spec.cropX.clamp(0, width - cw),
        y: spec.cropY.clamp(0, height - ch),
        width: cw,
        height: ch,
      );
    }

    final double aspect = spec.cropMode.aspect!;
    final int cw;
    final int ch;
    if (width / height > aspect) {
      ch = height;
      cw = (height * aspect).round();
    } else {
      cw = width;
      ch = (width / aspect).round();
    }
    return (
      x: (width - cw) ~/ 2,
      y: (height - ch) ~/ 2,
      width: cw.clamp(1, width),
      height: ch.clamp(1, height),
    );
  }

  /// 只换格式 / 只调质量，不动几何。
  ///
  /// 在后台 isolate 上执行，避免大图把界面卡住。
  static Future<ImagingResult> convert(
    Uint8List bytes,
    ConvertSpec spec, {
    String baseName = 'image',
  }) =>
      offload(() => convertSync(bytes, spec, baseName: baseName));

  /// [convert] 的同步实现。
  static ImagingResult convertSync(
    Uint8List bytes,
    ConvertSpec spec, {
    String baseName = 'image',
  }) {
    final img.Image source = ImageCodec.decode(bytes);
    final img.Image image = ImageCodec.flattenFrames(source);
    final List<String> notes = <String>[];

    final String from = ImageCodec.sniffFormat(bytes);
    if (source.numFrames > 1) {
      notes.add('动图只保留首帧（原图 ${source.numFrames} 帧）');
    }

    Uint8List out = ImageCodec.encode(image, spec.format, quality: spec.quality);

    if (spec.stripExif) {
      final int before = JpegCodec.exifBytes(out);
      out = JpegCodec.stripMetadata(out);
      notes.add(
        before > 0
            ? '已清除 EXIF / XMP（${ByteUtils.humanSize(before)}）'
            : '已清除 EXIF / XMP',
      );
    }

    if (spec.format == OutputFormat.jpeg) {
      notes.add('JPEG 质量 $spec.quality');
    }

    return ImagingResult(
      bytes: out,
      outputName: '$baseName.${spec.format.extension}',
      width: image.width,
      height: image.height,
      format: spec.format,
      inputSize: bytes.length,
      notes: <String>['$from → ${spec.format.label}', ...notes],
    );
  }

  /// 缩放 / 裁剪 / 旋转 / 翻转，一次完成。
  ///
  /// 在后台 isolate 上执行，避免大图把界面卡住。
  static Future<ImagingResult> transform(
    Uint8List bytes,
    TransformSpec spec, {
    String baseName = 'image',
  }) =>
      offload(() => transformSync(bytes, spec, baseName: baseName));

  /// [transform] 的同步实现。
  static ImagingResult transformSync(
    Uint8List bytes,
    TransformSpec spec, {
    String baseName = 'image',
  }) {
    final List<String> notes = <String>[];
    img.Image work = ImageCodec.flattenFrames(ImageCodec.decode(bytes));
    final String from = ImageCodec.sniffFormat(bytes);

    final int srcW = work.width;
    final int srcH = work.height;

    // 1. EXIF 方向 → 真实像素。
    //
    // 注意：`package:image` 的 JPEG 解码器**已经**在解码阶段读掉方向标记并
    // 把像素摆正了，所以这一支对 JPEG 通常不会触发。保留它是为了兜住
    // 其它解码路径（以及将来换库），避免某一版行为变化后几何计算悄悄错位。
    if (work.exif.imageIfd.hasOrientation && work.exif.imageIfd.orientation != 1) {
      work = img.bakeOrientation(work);
      notes.add('已按 EXIF 方向校正（$srcW×$srcH → ${work.width}×${work.height}）');
    }

    // 2. 旋转
    final int angle = ((spec.rotateDegrees % 360) + 360) % 360;
    if (angle != 0) {
      work = img.copyRotate(
        work,
        angle: angle.toDouble(),
        interpolation: img.Interpolation.cubic,
      );
      notes.add('旋转 $angle°');
    }

    // 3. 翻转
    if (spec.flipHorizontal || spec.flipVertical) {
      final img.FlipDirection dir = spec.flipHorizontal && spec.flipVertical
          ? img.FlipDirection.both
          : (spec.flipHorizontal
              ? img.FlipDirection.horizontal
              : img.FlipDirection.vertical);
      work = img.flip(work, direction: dir);
      notes.add(
        spec.flipHorizontal && spec.flipVertical
            ? '水平 + 垂直翻转'
            : (spec.flipHorizontal ? '水平翻转' : '垂直翻转'),
      );
    }

    // 4. 裁剪
    final ({int x, int y, int width, int height}) rect =
        cropRect(work.width, work.height, spec);
    if (rect.width != work.width || rect.height != work.height) {
      work = img.copyCrop(
        work,
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
      );
      notes.add('裁剪为 ${rect.width}×${rect.height}（${spec.cropMode.label}）');
    }

    // 5. 缩放
    if (spec.resizeMode != ResizeMode.none) {
      ({int width, int height}) target = targetSize(work.width, work.height, spec);

      // 「指定宽高」是用户的明确指令，不做放大保护；其余按比例的模式默认不放大
      if (!spec.allowUpscale &&
          spec.resizeMode != ResizeMode.exact &&
          (target.width > work.width || target.height > work.height)) {
        final double factor = math.min(
          1.0,
          math.min(work.width / target.width, work.height / target.height),
        );
        target = (
          width: math.max(1, (target.width * factor).round()),
          height: math.max(1, (target.height * factor).round()),
        );
        notes.add('已跳过放大（原图仅 ${work.width}×${work.height}）');
      }

      if (target.width != work.width || target.height != work.height) {
        work = img.copyResize(
          work,
          width: target.width,
          height: target.height,
          maintainAspect: false,
          interpolation: img.Interpolation.cubic,
        );
        notes.add('缩放为 ${target.width}×${target.height}');
      }
    }

    Uint8List out = ImageCodec.encode(work, spec.format, quality: spec.quality);

    if (!spec.keepExif) {
      out = JpegCodec.stripMetadata(out);
      notes.add('已清除原图 EXIF（几何变换后尺寸与方向信息已失效）');
    }

    return ImagingResult(
      bytes: out,
      outputName: '${baseName}_edited.${spec.format.extension}',
      width: work.width,
      height: work.height,
      format: spec.format,
      inputSize: bytes.length,
      notes: <String>['$from → ${spec.format.label}', ...notes],
    );
  }

  static ({int width, int height}) _scaled(int w, int h, double factor) => (
        width: math.max(1, (w * factor).round()),
        height: math.max(1, (h * factor).round()),
      );
}
