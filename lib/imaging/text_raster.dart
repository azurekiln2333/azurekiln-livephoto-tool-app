import 'dart:typed_data';
import 'dart:ui' as ui;

import 'imaging_models.dart';

/// 光栅化后的文字位图（直通 alpha 的 RGBA，非预乘）。
class RasterText {
  const RasterText({
    required this.width,
    required this.height,
    required this.rgba,
  });

  final int width;
  final int height;
  final Uint8List rgba;
}

/// 把一段文字画成 RGBA 位图。
///
/// 为什么不用 `package:image` 自带的点阵字体：它只带 Arial 点阵，
/// 中文会整片变成方块。这里借 Flutter 引擎的排版能力（也就是设备上的系统
/// 字体）来画，中英混排、字重、阴影都能正常呈现，鸿蒙上的中文也无需额外
/// 打包字体文件。
///
/// 返回的是 **straight alpha**（`rawStraightRgba`），因为后续用
/// `package:image` 的 `BlendMode.alpha` 做「over」合成时，公式
/// `dst·(1-a) + src·a` 要求源颜色是非预乘的。
Future<RasterText> rasterizeText({
  required String text,
  required double fontSize,
  required int colorValue,
  double opacity = 1,
  double maxWidth = 8192,
  bool shadow = true,
}) async {
  if (text.isEmpty) {
    throw const ImagingException('水印文字是空的', hint: '写点什么再导出。');
  }

  final double size = fontSize.clamp(6.0, 512.0);
  final double alpha = opacity.clamp(0.0, 1.0);

  final ui.ParagraphBuilder builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(
      fontSize: size,
      fontWeight: ui.FontWeight.w600,
      textAlign: ui.TextAlign.left,
      maxLines: 1,
    ),
  )
    ..pushStyle(
      ui.TextStyle(
        color: ui.Color(colorValue).withValues(alpha: alpha),
        fontSize: size,
        fontWeight: ui.FontWeight.w600,
        shadows: shadow
            ? <ui.Shadow>[
                ui.Shadow(
                  color: const ui.Color(0x66000000),
                  blurRadius: size * 0.18,
                  offset: ui.Offset(size * 0.04, size * 0.04),
                ),
              ]
            : null,
      ),
    )
    ..addText(text);

  final ui.Paragraph paragraph = builder.build()
    ..layout(ui.ParagraphConstraints(width: maxWidth));

  // 阴影会溢出行盒，留一点画布内边距，免得被切掉
  final double pad = shadow ? size * 0.3 : 0;
  final int width =
      (paragraph.maxIntrinsicWidth.ceil() + pad * 2).clamp(1, 1 << 16).toInt();
  final int height =
      (paragraph.height.ceil() + pad * 2).clamp(1, 1 << 16).toInt();

  final ui.PictureRecorder recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawParagraph(paragraph, ui.Offset(pad, pad));
  final ui.Picture picture = recorder.endRecording();

  ui.Image? image;
  try {
    image = await picture.toImage(width, height);
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) {
      throw const ImagingException('文字水印渲染失败', hint: '换一段短一点的文字试试。');
    }
    return RasterText(
      width: width,
      height: height,
      rgba: Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ),
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}
