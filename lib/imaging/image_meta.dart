import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/byte_utils.dart';
import '../core/jpeg_codec.dart';
import '../core/models.dart';
import 'image_codec.dart';
import 'imaging_models.dart';
import 'isolate_runner.dart';

/// 一行「字段名 → 值」，供界面直接铺成列表。
typedef MetaRow = ({String label, String value});

/// 读取图片概况与 EXIF。
class ImageMetaReader {
  const ImageMetaReader._();

  /// 只读文件头拿尺寸，不做完整解码 —— 12MP 的照片完整解码要几百毫秒，
  /// 而 EXIF 面板只需要知道「多大、什么格式」。
  static ImageMeta read(Uint8List bytes) {
    final String formatLabel = ImageCodec.sniffFormat(bytes);

    int width = 0;
    int height = 0;
    try {
      final img.Decoder? decoder = img.findDecoderForData(bytes);
      final img.DecodeInfo? info = decoder?.startDecode(bytes);
      width = info?.width ?? 0;
      height = info?.height ?? 0;
    } catch (_) {
      // 头部异常时退化成 0×0，界面会显示「未知」，不影响后续清理操作
    }

    final ExifSummary? exif = JpegCodec.readExif(bytes);
    return ImageMeta(
      formatLabel: formatLabel,
      width: width,
      height: height,
      size: bytes.length,
      hasExif: exif != null,
      exif: exif,
      exifBytes: JpegCodec.exifBytes(bytes),
    );
  }

  /// 把 EXIF 摘要拆成可展示的行。空字段直接不出现，避免满屏「—」。
  static List<MetaRow> rows(ImageMeta meta) {
    final ExifSummary? exif = meta.exif;
    final List<MetaRow> out = <MetaRow>[
      (label: '格式', value: meta.formatLabel),
      (
        label: '尺寸',
        value: meta.width > 0 && meta.height > 0
            ? '${meta.width} × ${meta.height}'
            : '未知',
      ),
      (label: '文件大小', value: ByteUtils.humanSize(meta.size)),
    ];
    if (exif == null) return out;

    void add(String label, String? value) {
      if (value == null || value.trim().isEmpty) return;
      out.add((label: label, value: value.trim()));
    }

    add('拍摄时间', _formatDate(exif.bestDate));
    add('设备品牌', exif.make);
    add('设备型号', exif.model);
    add('镜头', exif.lensModel);
    add('机身序列号', exif.serialNumber);
    add('方向标记', exif.orientation == null ? null : _orientationLabel(exif.orientation!));
    if (exif.hasGps) {
      out.add((label: '定位信息', value: '包含 GPS 坐标'));
    }
    return out;
  }

  static String? _formatDate(DateTime? value) {
    if (value == null) return null;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}:${two(value.second)}';
  }

  static String _orientationLabel(int orientation) => switch (orientation) {
        1 => '1 · 正常',
        2 => '2 · 水平镜像',
        3 => '3 · 旋转 180°',
        4 => '4 · 垂直镜像',
        5 => '5 · 转置',
        6 => '6 · 顺时针 90°',
        7 => '7 · 逆时针 90°',
        8 => '8 · 逆时针 90°（镜像）',
        _ => '$orientation',
      };
}

/// EXIF / XMP 清理。
///
/// 与其它工具不同，这里**不重新编码**：直接在 JPEG 段结构上做增删，
/// 因此画质与熵编码数据完全不变，只是把元数据段摘掉。
///
/// 清理本身很快（只是搬字节），但仍然放到后台 isolate，
/// 免得在一张 20MB 的图上复制几百毫秒。
class ExifTool {
  const ExifTool._();

  static Future<ImagingResult> clean(
    Uint8List bytes,
    ExifCleanSpec spec, {
    String baseName = 'image',
  }) =>
      offload(() => cleanSync(bytes, spec, baseName: baseName));

  static ImagingResult cleanSync(
    Uint8List bytes,
    ExifCleanSpec spec, {
    String baseName = 'image',
  }) {
    if (!JpegCodec.isJpeg(bytes)) {
      throw ImagingException(
        '${ImageCodec.sniffFormat(bytes)} 暂不支持元数据清理',
        hint: '目前只对 JPEG 做字节级清理，好处是不重新编码、画质零损失。',
      );
    }

    final int before = JpegCodec.exifBytes(bytes);
    final Uint8List out = JpegCodec.cleanMetadata(
      bytes,
      keepOrientation: spec.keepOrientation,
    );

    final List<String> notes = <String>[];
    if (before > 0) {
      notes.add('移除元数据 ${ByteUtils.humanSize(before)}');
    } else {
      notes.add('原图本来就没有 EXIF');
    }
    if (spec.keepOrientation) {
      notes.add('保留方向标记');
    }
    notes.add('字节级清理，未重新编码');

    final ImageMeta meta = ImageMetaReader.read(out);
    return ImagingResult(
      bytes: out,
      outputName: '${baseName}_clean.jpg',
      width: meta.width,
      height: meta.height,
      format: OutputFormat.jpeg,
      inputSize: bytes.length,
      notes: notes,
    );
  }
}
