/// 批量处理时的图片 / 视频配对规则。
///
/// 华为等设备的动态照片导出后常出现 `IMG_001.jpg` + `IMG_001_HEVC.mp4` 的命名，
/// 因此配对时除同名外还要尝试若干常见的视频后缀。
class Pairing {
  const Pairing._();

  static const List<String> imageExtensions = <String>['.jpg', '.jpeg'];
  static const List<String> videoExtensions = <String>['.mp4', '.mov'];
  static const List<String> videoStemSuffixes = <String>[
    '',
    '_HEVC',
    '_hevc',
    '_H265',
    '_h265',
    '_MP4',
  ];

  static String extensionOf(String name) {
    final int i = name.lastIndexOf('.');
    return i < 0 ? '' : name.substring(i).toLowerCase();
  }

  static String stemOf(String name) {
    final int i = name.lastIndexOf('.');
    return i < 0 ? name : name.substring(0, i);
  }

  static bool isImage(String name) =>
      imageExtensions.contains(extensionOf(name));

  static bool isVideo(String name) =>
      videoExtensions.contains(extensionOf(name));

  /// 为每个图片找同名的视频。返回顺序与输入中的图片顺序一致。
  static List<MediaPair> match(List<String> names) {
    final Map<String, String> videoByStem = <String, String>{};
    for (final String name in names) {
      if (!isVideo(name)) continue;
      videoByStem.putIfAbsent(stemOf(name), () => name);
    }

    final List<MediaPair> pairs = <MediaPair>[];
    for (final String name in names) {
      if (!isImage(name)) continue;
      final String stem = stemOf(name);
      String? video;
      for (final String suffix in videoStemSuffixes) {
        final String key = '$stem$suffix';
        final String? hit = videoByStem[key];
        if (hit != null) {
          video = hit;
          break;
        }
      }
      pairs.add(MediaPair(imageName: name, videoName: video));
    }
    return pairs;
  }
}

/// 一个待处理的图片 / 视频配对。
class MediaPair {
  const MediaPair({required this.imageName, this.videoName});

  final String imageName;
  final String? videoName;

  bool get isPaired => videoName != null;

  String get baseName => Pairing.stemOf(imageName);
}
