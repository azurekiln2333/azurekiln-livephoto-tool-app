import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'image_codec.dart';
import 'imaging_models.dart';
import 'text_raster.dart';

/// 水印：文字或图片，支持九宫格定位与平铺。
///
/// 文字水印走 [rasterizeText]（Flutter 引擎排版 → RGBA 位图），因此中文、
/// emoji 之外的常见字符都能正常显示；图片水印走 `package:image` 的缩放与
/// 合成。两者最终都归约成「一张带透明通道的覆盖层」，用同一套定位逻辑摆放。
class Watermarker {
  const Watermarker._();

  /// 给图片加水印。
  static Future<ImagingResult> apply(
    Uint8List bytes,
    WatermarkSpec spec, {
    String baseName = 'image',
  }) async {
    img.Image work = ImageCodec.flattenFrames(ImageCodec.decode(bytes));
    final String from = ImageCodec.sniffFormat(bytes);
    final List<String> notes = <String>[];

    if (work.exif.imageIfd.hasOrientation && work.exif.imageIfd.orientation != 1) {
      work = img.bakeOrientation(work);
    }

    final img.Image overlay = await buildOverlay(spec, work.width, work.height);

    if (spec.tile) {
      tile(work, overlay, spec);
      notes.add('平铺水印');
    } else {
      place(work, overlay, spec);
      notes.add('${spec.position.label} · ${overlay.width}×${overlay.height}');
    }

    final Uint8List out =
        ImageCodec.encode(work, spec.format, quality: spec.quality);

    return ImagingResult(
      bytes: out,
      outputName: '${baseName}_wm.${spec.format.extension}',
      width: work.width,
      height: work.height,
      format: spec.format,
      inputSize: bytes.length,
      notes: <String>['$from → ${spec.format.label}', spec.kind.label, ...notes],
    );
  }

  /// 生成覆盖层位图。
  ///
  /// `spec.scale` 的含义按类型区分：
  /// - 文字水印 → 字号占**短边**的比例（默认 0.055 ≈ 5.5%）
  /// - 图片水印 → 高度占**短边**的比例（默认 0.055 偏小，界面会给到 0.12 左右）
  static Future<img.Image> buildOverlay(
    WatermarkSpec spec,
    int canvasWidth,
    int canvasHeight,
  ) async {
    final int shortSide = math.min(canvasWidth, canvasHeight);

    switch (spec.kind) {
      case WatermarkKind.text:
        final String text = spec.text.trim();
        if (text.isEmpty) {
          throw const ImagingException('水印文字是空的', hint: '写点什么再导出。');
        }
        final RasterText raster = await rasterizeText(
          text: text,
          fontSize: math.max(8, shortSide * spec.scale),
          colorValue: spec.colorValue,
          opacity: spec.opacity,
          maxWidth: math.max(64, canvasWidth.toDouble()),
        );
        return img.Image.fromBytes(
          width: raster.width,
          height: raster.height,
          bytes: Uint8List.fromList(raster.rgba).buffer,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );

      case WatermarkKind.image:
        final Uint8List? raw = spec.imageBytes;
        if (raw == null || raw.isEmpty) {
          throw const ImagingException('还没选择水印图片', hint: '选一张 PNG（带透明通道效果最好）。');
        }
        img.Image mark = ImageCodec.flattenFrames(ImageCodec.decode(raw));
        final int targetHeight = math.max(8, (shortSide * spec.scale).round());
        final double ratio = targetHeight / mark.height;
        mark = img.copyResize(
          mark,
          width: math.max(1, (mark.width * ratio).round()),
          height: targetHeight,
          maintainAspect: false,
          interpolation: img.Interpolation.cubic,
        );
        return withOpacity(mark, spec.opacity);
    }
  }

  /// 按比例压低 alpha。3 通道的图先展开成 4 通道再改，避免丢通道。
  static img.Image withOpacity(img.Image image, double opacity) {
    final double factor = opacity.clamp(0.0, 1.0);
    if (factor >= 1) return image;
    final img.Image rgba =
        image.numChannels == 4 ? image : image.convert(numChannels: 4);
    for (final img.Pixel p in rgba) {
      p.a = (p.a * factor).clamp(0, 255);
    }
    return rgba;
  }

  /// 把覆盖层摆到指定角落 / 居中。
  static void place(img.Image canvas, img.Image overlay, WatermarkSpec spec) {
    final int margin = math.max(
      0,
      (math.min(canvas.width, canvas.height) * spec.margin).round(),
    );
    final int x;
    final int y;
    switch (spec.position) {
      case WatermarkPosition.topLeft:
        x = margin;
        y = margin;
      case WatermarkPosition.topRight:
        x = canvas.width - overlay.width - margin;
        y = margin;
      case WatermarkPosition.bottomLeft:
        x = margin;
        y = canvas.height - overlay.height - margin;
      case WatermarkPosition.bottomRight:
        x = canvas.width - overlay.width - margin;
        y = canvas.height - overlay.height - margin;
      case WatermarkPosition.center:
        x = (canvas.width - overlay.width) ~/ 2;
        y = (canvas.height - overlay.height) ~/ 2;
    }
    // compositeImage 只挡住了右下越界，左上越界需要自己夹住
    _composite(canvas, overlay, math.max(0, x), math.max(0, y));
  }

  /// 网格平铺。不旋转覆盖层，避免插值在透明边缘留下灰边。
  static void tile(img.Image canvas, img.Image overlay, WatermarkSpec spec) {
    final int gapX = overlay.width + math.max(12, (overlay.width * 0.7).round());
    final int gapY =
        overlay.height + math.max(12, (overlay.height * 1.4).round());
    for (int y = gapY ~/ 2; y < canvas.height; y += gapY) {
      for (int x = gapX ~/ 2; x < canvas.width; x += gapX) {
        _composite(canvas, overlay, x, y);
      }
    }
  }

  /// 显式给出 dstW / dstH，否则 `compositeImage` 会在覆盖层比画布大时
  /// 悄悄把目标区域缩到画布尺寸，导致水印被压缩变形。
  static void _composite(img.Image canvas, img.Image overlay, int x, int y) {
    if (x >= canvas.width || y >= canvas.height) return;
    img.compositeImage(
      canvas,
      overlay,
      dstX: x,
      dstY: y,
      dstW: overlay.width,
      dstH: overlay.height,
    );
  }
}
