/// 图片处理核心层。
///
/// 只依赖 `package:image`（纯 Dart）与 `dart:ui`（文字光栅化），
/// 不碰任何平台通道，因此桌面 / 鸿蒙 / Web 行为一致。
library;

export 'image_codec.dart';
export 'image_meta.dart';
export 'image_ops.dart';
export 'imaging_models.dart';
export 'isolate_runner.dart';
export 'text_raster.dart';
export 'watermark.dart';
