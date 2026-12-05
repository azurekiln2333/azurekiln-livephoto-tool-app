import 'dart:typed_data';

/// 单文件动态照片的容器类型。
///
/// - [huaweiTrailer]：华为 / 鸿蒙原生容器。`JPEG + MP4 + 40 字节 trailer`，
///   trailer 后半段是 ASCII 的 `LIVE_<MP4 字节数>`，鸿蒙相册靠它识别动态照片。
/// - [googleMotionPhoto]：Google 标准 Motion Photo。JPEG 内 APP1 XMP 声明
///   `GCamera:MotionPhoto="1"` 并用 `Item:Length` 记录视频长度，视频直接追加在 JPEG 之后。
/// - [googleMicroVideo]：Google 早期 MicroVideo 格式，元数据为 `GCamera:MicroVideoOffset`。
enum LivePhotoContainerKind {
  huaweiTrailer,
  googleMotionPhoto,
  googleMicroVideo,
  none,
}

extension LivePhotoContainerKindX on LivePhotoContainerKind {
  String get label => switch (this) {
        LivePhotoContainerKind.huaweiTrailer => '鸿蒙原生容器',
        LivePhotoContainerKind.googleMotionPhoto => 'Google Motion Photo',
        LivePhotoContainerKind.googleMicroVideo => 'Google MicroVideo',
        LivePhotoContainerKind.none => '普通静态照片',
      };

  String get shortLabel => switch (this) {
        LivePhotoContainerKind.huaweiTrailer => '鸿蒙',
        LivePhotoContainerKind.googleMotionPhoto => 'Motion Photo',
        LivePhotoContainerKind.googleMicroVideo => 'MicroVideo',
        LivePhotoContainerKind.none => '静态',
      };
}

/// 输出容器的写入策略。
enum ContainerStrategy {
  /// 同时写 XMP 与 trailer，兼容鸿蒙相册 + Google / 微软相册（默认，推荐）。
  hybrid,

  /// 只写鸿蒙 40 字节 trailer。
  huaweiOnly,

  /// 只写 Google Motion Photo XMP。
  googleOnly,
}

extension ContainerStrategyX on ContainerStrategy {
  String get label => switch (this) {
        ContainerStrategy.hybrid => '双格式兼容（推荐）',
        ContainerStrategy.huaweiOnly => '仅鸿蒙原生',
        ContainerStrategy.googleOnly => '仅 Google Motion Photo',
      };

  String get description => switch (this) {
        ContainerStrategy.hybrid =>
          '写入 Google XMP + 鸿蒙 trailer，鸿蒙相册、Google 相册、微软相册都能识别',
        ContainerStrategy.huaweiOnly => '只写鸿蒙 40 字节 trailer，最贴近华为相机原始结构',
        ContainerStrategy.googleOnly => '只写 XMP 段，适合导出到 Google / 微软生态',
      };

  bool get writesXmp => this != ContainerStrategy.huaweiOnly;

  bool get writesTrailer => this != ContainerStrategy.googleOnly;
}

/// 合并参数。
class MergeOptions {
  const MergeOptions({
    this.strategy = ContainerStrategy.hybrid,
    this.captureId,
    this.reuseSourceExtras = true,
    this.verifyAfterBuild = true,
  });

  final ContainerStrategy strategy;

  /// trailer 前 20 字节的采集标识（ASCII）。为空时沿用源图标识或使用默认值。
  final String? captureId;

  /// 源图本身是鸿蒙动态照片时，是否沿用其 EOI 之后的附加数据（ctrace / DfxData 等）。
  final bool reuseSourceExtras;

  /// 构建完成后立刻回读校验，确保输出可被自身解析器识别。
  final bool verifyAfterBuild;

  MergeOptions copyWith({
    ContainerStrategy? strategy,
    String? captureId,
    bool? reuseSourceExtras,
    bool? verifyAfterBuild,
  }) =>
      MergeOptions(
        strategy: strategy ?? this.strategy,
        captureId: captureId ?? this.captureId,
        reuseSourceExtras: reuseSourceExtras ?? this.reuseSourceExtras,
        verifyAfterBuild: verifyAfterBuild ?? this.verifyAfterBuild,
      );
}

/// 拆分参数。
class SplitOptions {
  const SplitOptions({
    this.trimImageToEoi = false,
    this.stripXmp = false,
  });

  /// 只导出到 EOI 为止的纯图片，丢弃 EOI 之后的填充与 ctrace 附加数据。
  final bool trimImageToEoi;

  /// 导出图片时移除内嵌的 XMP 段，得到更干净的静态照片。
  final bool stripXmp;

  SplitOptions copyWith({bool? trimImageToEoi, bool? stripXmp}) =>
      SplitOptions(
        trimImageToEoi: trimImageToEoi ?? this.trimImageToEoi,
        stripXmp: stripXmp ?? this.stripXmp,
      );
}

/// 解析出来的容器结构信息。
class LivePhotoInfo {
  const LivePhotoInfo({
    required this.totalSize,
    required this.kind,
    required this.imageSize,
    required this.videoSize,
    required this.videoOffset,
    this.captureId,
    this.trailer,
    this.xmp,
    this.extrasSize = 0,
    this.exif,
    this.warnings = const <String>[],
  });

  final int totalSize;
  final LivePhotoContainerKind kind;

  /// 图片部分长度（含 EOI 之后的附加数据）。
  final int imageSize;

  /// 视频部分长度。
  final int videoSize;

  /// 视频在文件中的起始偏移。
  final int videoOffset;

  /// 鸿蒙 trailer 中的采集标识。
  final String? captureId;

  /// 原始 40 字节 trailer。
  final Uint8List? trailer;

  /// 原始 XMP 文本（若有）。
  final String? xmp;

  /// EOI 之后、视频之前的附加数据长度。
  final int extrasSize;

  final ExifSummary? exif;

  final List<String> warnings;

  bool get isLivePhoto => kind != LivePhotoContainerKind.none;

  /// 视频起始位置之后的字节是否看起来像 ISO-BMFF（ftyp）。
  bool get hasValidVideo => videoSize > 0;

  String get summary {
    final StringBuffer sb = StringBuffer();
    sb.writeln('容器类型：${kind.label}');
    sb.writeln('文件大小：${_size(totalSize)}');
    sb.writeln('图片部分：${_size(imageSize)}');
    sb.writeln('视频部分：${_size(videoSize)}（偏移 $videoOffset）');
    if (extrasSize > 0) {
      sb.writeln('附加数据：${_size(extrasSize)}（EOI 之后 / 视频之前）');
    }
    if (captureId != null && captureId!.isNotEmpty) {
      sb.writeln('采集标识：$captureId');
    }
    if (exif != null) {
      final ExifSummary e = exif!;
      if (e.dateTimeOriginal != null) {
        sb.writeln('拍摄时间：${e.dateTimeOriginal}');
      }
      if (e.make != null || e.model != null) {
        sb.writeln('设备：${[e.make, e.model].whereType<String>().join(' ')}');
      }
      if (e.imageWidth != null && e.imageHeight != null) {
        sb.writeln('尺寸：${e.imageWidth} × ${e.imageHeight}');
      }
    }
    if (xmp != null) {
      sb.writeln('XMP：已内嵌（${xmp!.length} 字符）');
    }
    return sb.toString().trimRight();
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const List<String> units = <String>['KB', 'MB', 'GB'];
    double v = bytes / 1024;
    int u = 0;
    while (v >= 1024 && u < units.length - 1) {
      v /= 1024;
      u++;
    }
    return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} ${units[u]}';
  }
}

/// EXIF 摘要。
class ExifSummary {
  const ExifSummary({
    this.dateTimeOriginal,
    this.dateTime,
    this.make,
    this.model,
    this.imageWidth,
    this.imageHeight,
    this.orientation,
    this.hasGps = false,
    this.serialNumber,
    this.lensModel,
  });

  final DateTime? dateTimeOriginal;
  final DateTime? dateTime;
  final String? make;
  final String? model;
  final int? imageWidth;
  final int? imageHeight;
  final int? orientation;

  /// 是否含 GPS 定位信息（IFD0 中的 GPSInfoIFD 指针 0x8825）。
  final bool hasGps;

  /// 机身序列号（ExifIFD 0xA431），属于隐私字段。
  final String? serialNumber;

  /// 镜头型号（ExifIFD 0xA434）。
  final String? lensModel;

  /// 优先使用原始拍摄时间。
  DateTime? get bestDate => dateTimeOriginal ?? dateTime;

  /// 可能涉及隐私的字段，供「清理 EXIF」功能提示用户。
  List<String> get privacyFields => <String>[
        if (hasGps) 'GPS 定位',
        if (serialNumber != null && serialNumber!.isNotEmpty) '机身序列号',
        if (bestDate != null) '拍摄时间',
        if (model != null && model!.isNotEmpty) '设备型号',
      ];

  bool get isEmpty =>
      dateTimeOriginal == null &&
      dateTime == null &&
      make == null &&
      model == null &&
      imageWidth == null &&
      imageHeight == null &&
      // orientation 1 是「正常方向」，不算有效信息；但 6/8 这类旋转标记必须
      // 算数，否则「只保留方向」的 EXIF 清理结果会被当成空块丢掉。
      (orientation == null || orientation == 1) &&
      !hasGps &&
      serialNumber == null &&
      lensModel == null;
}

/// 合并结果。
class MergeResult {
  const MergeResult({
    required this.bytes,
    required this.info,
    required this.outputName,
    this.notes = const <String>[],
  });

  final Uint8List bytes;
  final LivePhotoInfo info;
  final String outputName;
  final List<String> notes;

  int get size => bytes.length;
}

/// 拆分结果。
class SplitResult {
  const SplitResult({
    required this.imageBytes,
    required this.videoBytes,
    required this.baseName,
    required this.info,
    this.notes = const <String>[],
  });

  final Uint8List imageBytes;
  final Uint8List videoBytes;
  final String baseName;
  final LivePhotoInfo info;
  final List<String> notes;

  String get imageName => '$baseName.jpg';
  String get videoName => '$baseName.mp4';
}

/// 业务错误，携带可直接展示给用户的中文提示。
class LivePhotoException implements Exception {
  LivePhotoException(this.message, {this.hint});

  final String message;
  final String? hint;

  @override
  String toString() => hint == null ? message : '$message\n$hint';
}
