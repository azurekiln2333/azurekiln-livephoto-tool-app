import 'dart:typed_data';

import 'byte_utils.dart';
import 'containers.dart';
import 'jpeg_codec.dart';
import 'models.dart';

/// 单文件动态照片的合成 / 拆分引擎。
///
/// 全部逻辑为纯 Dart 字节操作，不依赖原生图像库，因此同一套实现可以跑在
/// 鸿蒙、桌面和 Web 上，也便于用真实样本做逐字节回归测试。
class LivePhotoEngine {
  const LivePhotoEngine._();

  static const List<int> _ftyp = <int>[0x66, 0x74, 0x79, 0x70]; // "ftyp"

  /// 判断一段字节是否是 ISO-BMFF（MP4 / MOV）视频。
  static bool looksLikeVideo(Uint8List data) =>
      data.length >= 12 && ByteUtils.indexOf(data, _ftyp, 0) == 4;

  /// 解析文件结构。
  static LivePhotoInfo inspect(Uint8List bytes) {
    final List<String> warnings = <String>[];
    final ExifSummary? exif = bytes.isEmpty ? null : JpegCodec.readExif(bytes);
    final int total = bytes.length;

    // ---------- 1. 鸿蒙 / 华为原生容器 ----------
    final HuaweiTrailer? trailer = HuaweiTrailer.decode(bytes);
    if (trailer != null && JpegCodec.isJpeg(bytes)) {
      int videoOffset = total - trailer.videoSize - HuaweiTrailer.byteLength;
      if (videoOffset > 2) {
        if (!_hasFtyp(bytes, videoOffset)) {
          final int fallback = _searchFtyp(bytes, videoOffset, 512);
          if (fallback > 0) {
            warnings.add('trailer 记录的视频长度与实际边界不一致，已按 ftyp 特征码校正');
            videoOffset = fallback;
          } else {
            warnings.add('未在记录位置找到 MP4 的 ftyp 特征码，容器可能已损坏');
          }
        }
        final int videoSize = total - videoOffset - HuaweiTrailer.byteLength;
        final int imageEnd = JpegCodec.findImageEnd(bytes, limit: videoOffset);
        final int extras = imageEnd > 0 ? videoOffset - imageEnd : 0;
        return LivePhotoInfo(
          totalSize: total,
          kind: LivePhotoContainerKind.huaweiTrailer,
          imageSize: videoOffset,
          videoSize: videoSize < 0 ? 0 : videoSize,
          videoOffset: videoOffset,
          captureId: trailer.captureId,
          trailer: trailer.encode(),
          xmp: JpegCodec.readXmp(bytes, limit: videoOffset),
          extrasSize: extras < 0 ? 0 : extras,
          exif: exif,
          warnings: warnings,
        );
      }
      warnings.add('trailer 记录的视频长度超出文件范围');
    }

    // ---------- 2. Google Motion Photo / MicroVideo ----------
    final String? xmp = JpegCodec.readXmp(bytes);
    if (xmp != null && MotionPhotoXmp.describesLivePhoto(xmp)) {
      final int? videoLength = MotionPhotoXmp.parseVideoLength(xmp);
      if (videoLength != null && videoLength > 0 && videoLength < total) {
        final int videoOffset = total - videoLength;
        if (_hasFtyp(bytes, videoOffset) ||
            _searchFtyp(bytes, videoOffset, 512) > 0) {
          final int imageEnd = JpegCodec.findImageEnd(bytes, limit: videoOffset);
          return LivePhotoInfo(
            totalSize: total,
            kind: MotionPhotoXmp.declaresMotionPhoto(xmp)
                ? LivePhotoContainerKind.googleMotionPhoto
                : LivePhotoContainerKind.googleMicroVideo,
            imageSize: videoOffset,
            videoSize: videoLength,
            videoOffset: videoOffset,
            xmp: xmp,
            extrasSize: imageEnd > 0 ? videoOffset - imageEnd : 0,
            exif: exif,
            warnings: warnings,
          );
        }
        warnings.add('XMP 声明的视频长度与实际数据不匹配');
      } else {
        warnings.add('XMP 中未找到有效的视频长度');
      }
    }

    // ---------- 3. 普通静态照片 ----------
    final int imageEnd = JpegCodec.findImageEnd(bytes);
    return LivePhotoInfo(
      totalSize: total,
      kind: LivePhotoContainerKind.none,
      imageSize: total,
      videoSize: 0,
      videoOffset: total,
      xmp: xmp,
      extrasSize: imageEnd > 0 && imageEnd < total ? total - imageEnd : 0,
      exif: exif,
      warnings: warnings,
    );
  }

  static bool _hasFtyp(Uint8List d, int offset) {
    if (offset < 0 || offset + 8 > d.length) return false;
    return ByteUtils.indexOf(d, _ftyp, offset) == offset + 4;
  }

  /// 判断 EOI 之后的尾部数据是否是华为 / 鸿蒙的元数据盒（ctrace、DfxData 等）。
  static bool looksLikeHuaweiExtras(Uint8List tail) {
    if (tail.isEmpty) return false;
    // 只扫描尾部 4KB，避免在大文件上做无意义的全量搜索
    final int from = tail.length > 4096 ? tail.length - 4096 : 0;
    final Uint8List window = ByteUtils.view(tail, from);
    for (final String tag in const <String>['ctrace', 'DfxData', 'HWEX']) {
      if (ByteUtils.indexOf(window, ByteUtils.ascii(tag)) >= 0) return true;
    }
    return false;
  }

  /// 在 [center] 附近查找 ftyp，返回 ISO-BMFF box 起点（size 字段位置）。
  static int _searchFtyp(Uint8List d, int center, int radius) {
    final int from = (center - radius).clamp(0, d.length);
    final int to = (center + radius).clamp(0, d.length);
    final int idx = ByteUtils.indexOf(d, _ftyp, from);
    if (idx < 0 || idx > to) return -1;
    return idx - 4;
  }

  // ------------------------------------------------------------------
  // 合成
  // ------------------------------------------------------------------

  /// 把图片与视频合成为**单个**动态照片文件。
  static MergeResult merge({
    required Uint8List imageBytes,
    required Uint8List videoBytes,
    required String outputBaseName,
    MergeOptions options = const MergeOptions(),
  }) {
    if (!JpegCodec.isJpeg(imageBytes)) {
      throw LivePhotoException(
        '图片不是有效的 JPEG 文件',
        hint: '请选择 .jpg / .jpeg 作为封面图。HEIC / PNG 需要先转换为 JPEG。',
      );
    }
    if (!looksLikeVideo(videoBytes)) {
      throw LivePhotoException(
        '视频不是有效的 MP4 / MOV 文件',
        hint: '视频开头应包含 ISO-BMFF 的 ftyp 特征码，请确认文件未损坏。',
      );
    }

    final List<String> notes = <String>[];

    // 1. 取出纯图片部分。若源图本身就是动态照片，先剥掉它的视频与 trailer。
    final LivePhotoInfo source = inspect(imageBytes);
    Uint8List imagePart;
    Uint8List extras = Uint8List(0);
    String? sourceCaptureId;

    if (source.isLivePhoto) {
      sourceCaptureId = source.captureId;
      final int imageEnd = JpegCodec.findImageEnd(imageBytes, limit: source.imageSize);
      if (options.reuseSourceExtras && imageEnd > 0 && imageEnd < source.imageSize) {
        extras = ByteUtils.view(imageBytes, imageEnd, source.imageSize);
        imagePart = ByteUtils.view(imageBytes, 0, imageEnd);
        notes.add('沿用源图 EOI 之后的鸿蒙附加数据（${extras.length} 字节）');
      } else {
        imagePart = ByteUtils.view(imageBytes, 0, imageEnd > 0 ? imageEnd : source.imageSize);
      }
      notes.add('源图本身是动态照片，已自动剥离其内嵌视频');
    } else {
      final int imageEnd = JpegCodec.findImageEnd(imageBytes);
      if (imageEnd <= 0) {
        throw LivePhotoException('未找到 JPEG 的 EOI 结束标记，文件可能不完整');
      }
      imagePart = ByteUtils.view(imageBytes, 0, imageEnd);
      final int trailing = imageBytes.length - imageEnd;
      if (trailing > 0) {
        final Uint8List tail = ByteUtils.view(imageBytes, imageEnd);
        if (options.reuseSourceExtras && looksLikeHuaweiExtras(tail)) {
          // 源图是从动态照片里拆出来的图片，尾部仍带着华为的 ctrace / DfxData 元数据盒，
          // 沿用它可以最大程度贴近相机原始结构。
          extras = tail;
          notes.add('沿用源图 EOI 之后的鸿蒙附加数据（$trailing 字节）');
        } else {
          notes.add('已丢弃源图 EOI 之后的 $trailing 字节非标准尾部数据');
        }
      }
    }

    // 2. 写入 XMP（可选）
    Uint8List jpeg = imagePart;
    if (options.strategy.writesXmp) {
      final int before = jpeg.length;
      jpeg = JpegCodec.stripXmp(jpeg);
      if (before != jpeg.length) {
        notes.add('已移除源图原有的 XMP 段，避免元数据冲突');
      }
      jpeg = JpegCodec.insertApp1(
        jpeg,
        MotionPhotoXmp.buildApp1Payload(videoBytes.length),
      );
    }

    // 3. 组装单文件
    final String captureId = options.captureId ??
        (sourceCaptureId != null && sourceCaptureId.isNotEmpty
            ? sourceCaptureId
            : HuaweiTrailer.defaultCaptureId);

    final List<List<int>> parts = <List<int>>[
      jpeg,
      if (extras.isNotEmpty) extras,
      videoBytes,
      if (options.strategy.writesTrailer)
        HuaweiTrailer(captureId: captureId, videoSize: videoBytes.length).encode(),
    ];
    final Uint8List output = ByteUtils.concat(parts);

    // 4. 回读校验
    final LivePhotoInfo info = inspect(output);
    if (options.verifyAfterBuild) {
      if (!info.isLivePhoto) {
        throw LivePhotoException(
          '合成结果自检失败：未能识别出动态照片容器',
          hint: '请把该样本反馈给开发者以便定位。',
        );
      }
      if (info.videoSize != videoBytes.length) {
        throw LivePhotoException(
          '合成结果自检失败：视频长度不一致',
          hint: '期望 ${videoBytes.length} 字节，实际 ${info.videoSize} 字节。',
        );
      }
      notes.add('自检通过：${info.kind.label}，图片 ${ByteUtils.humanSize(info.imageSize)}'
          ' + 视频 ${ByteUtils.humanSize(info.videoSize)}');
    }

    return MergeResult(
      bytes: output,
      info: info,
      outputName: '${_sanitize(outputBaseName)}.jpg',
      notes: notes,
    );
  }

  // ------------------------------------------------------------------
  // 拆分
  // ------------------------------------------------------------------

  /// 把单个动态照片文件拆回图片与视频。
  static SplitResult split(
    Uint8List bytes, {
    String baseName = 'livephoto',
    SplitOptions options = const SplitOptions(),
  }) {
    final LivePhotoInfo info = inspect(bytes);
    if (!info.isLivePhoto) {
      throw LivePhotoException(
        '这不是动态照片文件',
        hint: '未检测到鸿蒙 trailer 或 Motion Photo XMP 元数据，可能只是普通静态照片。',
      );
    }

    Uint8List imageBytes = ByteUtils.view(bytes, 0, info.imageSize);
    final Uint8List videoBytes =
        ByteUtils.view(bytes, info.videoOffset, info.videoOffset + info.videoSize);

    if (!looksLikeVideo(videoBytes)) {
      throw LivePhotoException(
        '提取出的视频数据无效',
        hint: '未在视频头部找到 ftyp 特征码，容器可能已损坏。',
      );
    }

    final List<String> notes = <String>[];
    if (options.trimImageToEoi) {
      final int imageEnd = JpegCodec.findImageEnd(imageBytes);
      if (imageEnd > 0 && imageEnd < imageBytes.length) {
        notes.add('已裁剪 EOI 之后的 ${imageBytes.length - imageEnd} 字节附加数据');
        imageBytes = ByteUtils.view(imageBytes, 0, imageEnd);
      }
    }
    if (options.stripXmp) {
      final int before = imageBytes.length;
      imageBytes = JpegCodec.stripXmp(imageBytes);
      if (before != imageBytes.length) {
        notes.add('已移除 XMP 段，图片可作为普通静态照片使用');
      }
    }

    return SplitResult(
      imageBytes: imageBytes,
      videoBytes: videoBytes,
      baseName: _sanitize(baseName),
      info: info,
      notes: notes,
    );
  }

  static String _sanitize(String name) {
    final String cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_').trim();
    final String trimmed = cleaned.replaceAll(RegExp(r'^[._]+|[._]+$'), '');
    return trimmed.isEmpty ? 'livephoto' : trimmed;
  }
}
