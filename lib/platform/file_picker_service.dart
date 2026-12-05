import 'package:flutter/material.dart';

import '../../core/pairing.dart';
import '../../ui/widgets/local_file_picker.dart';
import 'media_gateway.dart';

/// 统一的媒体文件选择入口。
///
/// 鸿蒙走系统选择器（PhotoViewPicker / DocumentViewPicker），
/// 桌面端走内置文件浏览器，界面层不需要关心差异。
class FilePickerService {
  const FilePickerService(this._gateway);

  final MediaGateway _gateway;

  static const List<String> imageExtensions = Pairing.imageExtensions;
  static const List<String> videoExtensions = Pairing.videoExtensions;

  /// 选择普通图片（压缩 / 尺寸 / EXIF / 水印这些图片工具用）。
  ///
  /// 与动态照片不同，这里就是「一张静态图」，鸿蒙上走相册的 IMAGE_TYPE 选择器，
  /// 桌面端走内置文件浏览器。
  Future<List<MediaFile>> pickImages(BuildContext context, {int maxCount = 1}) =>
      _pick(context, PickKind.image, maxCount, '选择图片', imageExtensions);

  /// 选择单个文件作为动态照片输入（动态照片容器同样是 .jpg）。
  ///
  /// 图片与视频不提供分开选择的入口：它们本来就是同一张动态照片的两个部分。
  /// 鸿蒙上相册选择器能一次带回两者，见 `MediaGateway.pickLivePhoto`。
  Future<List<MediaFile>> pickLivePhotos(BuildContext context, {int maxCount = 20}) =>
      _pick(context, PickKind.livePhoto, maxCount, '选择动态照片文件', imageExtensions);

  Future<List<MediaFile>> _pick(
    BuildContext context,
    PickKind kind,
    int maxCount,
    String title,
    List<String> extensions,
  ) async {
    final List<MediaFile>? native =
        await _gateway.pickNative(kind: kind, maxCount: maxCount);
    if (native != null) return native;
    if (!context.mounted) return <MediaFile>[];

    final List<String>? paths = await LocalFilePicker.pickFiles(
      context,
      title: title,
      extensions: extensions,
      allowMultiple: maxCount > 1,
    );
    if (paths == null) return <MediaFile>[];
    return paths.map((String p) => MediaFile.fromPath(p)).toList();
  }

  /// 选择输出目录。鸿蒙沙箱外不可选时返回 null。
  Future<String?> pickOutputDirectory(BuildContext context, {String? initial}) async {
    if (_gateway.isNative) return null;
    return LocalFilePicker.pickDirectory(
      context,
      title: '选择输出文件夹',
      initialDirectory: initial,
    );
  }

  /// 选择包含图片与视频的素材文件夹（批量合成用）。
  Future<String?> pickSourceDirectory(BuildContext context, {String? initial}) async {
    if (_gateway.isNative) return null;
    return LocalFilePicker.pickDirectory(
      context,
      title: '选择素材文件夹',
      initialDirectory: initial,
    );
  }
}
