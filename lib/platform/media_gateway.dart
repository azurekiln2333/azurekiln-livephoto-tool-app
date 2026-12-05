import 'dart:io';

import 'package:flutter/services.dart';

/// 一个被选中的媒体文件。
class MediaFile {
  const MediaFile({required this.path, required this.name, required this.size});

  final String path;
  final String name;
  final int size;

  String get extension {
    final int i = name.lastIndexOf('.');
    return i < 0 ? '' : name.substring(i).toLowerCase();
  }

  String get baseName {
    final int i = name.lastIndexOf('.');
    return i < 0 ? name : name.substring(0, i);
  }

  bool get isImage => const <String>['.jpg', '.jpeg'].contains(extension);
  bool get isVideo => const <String>['.mp4', '.mov'].contains(extension);

  static MediaFile fromPath(String path, {int? size}) {
    final String name = path.split(RegExp(r'[\\/]')).last;
    return MediaFile(
      path: path,
      name: name,
      size: size ?? (File(path).existsSync() ? File(path).lengthSync() : 0),
    );
  }
}

/// 应用沙箱目录。
class AppDirs {
  const AppDirs({required this.files, required this.cache});

  final String files;
  final String cache;
}

/// 从系统相册一次性选中的动态照片：图片与视频同时返回。
///
/// 鸿蒙相册选择器可以按「动态照片」过滤，用户选一张，系统就把内嵌的
/// 图片与视频两个资源一起交出来，不需要分别挑两遍。
class LivePhotoPick {
  const LivePhotoPick({
    required this.imagePath,
    required this.videoPath,
    required this.name,
  });

  final String imagePath;
  final String videoPath;
  final String name;

  MediaFile get image => MediaFile.fromPath(imagePath);
  MediaFile get video => MediaFile.fromPath(videoPath);
}

/// 系统文件选择器的类型。
enum PickKind {
  /// 图片（封面）
  image,

  /// 视频
  video,

  /// 任意动态照片容器（.jpg）
  livePhoto,
}

/// 平台能力抽象。
///
/// 鸿蒙走原生 MethodChannel（系统文件选择器 + 相册接口），
/// 桌面 / 其他平台用 dart:io 直接读写，保证同一套界面到处可用。
abstract class MediaGateway {
  /// 是否由原生通道提供能力（鸿蒙）。
  bool get isNative;

  /// 平台名称，用于「关于」页展示。
  String get platformName;

  Future<AppDirs> dirs();

  /// 调用系统选择器。平台不支持时返回 null，由界面层回退到内置文件浏览器。
  Future<List<MediaFile>?> pickNative({
    required PickKind kind,
    required int maxCount,
  });

  /// 从系统相册一次性选择一张动态照片，同时拿到其中的图片与视频。
  ///
  /// 用户取消返回 null；平台不支持（桌面端没有相册概念）同样返回 null，
  /// 由界面回退到「分别选择图片和视频」。设备或系统版本不支持该能力时抛异常。
  Future<LivePhotoPick?> pickLivePhoto();

  Future<Uint8List?> read(String path);

  /// 写入应用沙箱，返回沙箱路径。用于把合成结果交给系统相册接口。
  Future<String?> writeTemp({required String name, required Uint8List bytes});

  /// 弹出系统「另存为」。平台不支持时返回 null。
  Future<String?> saveAs({required String name, required Uint8List bytes});

  /// 写入指定目录。桌面端使用；鸿蒙沙箱外不可写时返回 null。
  Future<String?> writeToDirectory({
    required String dir,
    required String name,
    required Uint8List bytes,
  });

  /// 通过系统相册接口保存为「动态照片」资产。不支持时返回 null。
  Future<String?> saveToAlbum({
    required String imagePath,
    required String videoPath,
  });

  /// 清理沙箱临时文件。
  Future<void> clearTemp();
}

/// 原生方法通道名，与 ohos 侧 ArkTS 实现保持一致。
const String kNativeChannel = 'livephoto/native';

/// 鸿蒙原生实现。
class OhosMediaGateway implements MediaGateway {
  OhosMediaGateway() : _channel = const MethodChannel(kNativeChannel);

  final MethodChannel _channel;

  @override
  bool get isNative => true;

  @override
  String get platformName => 'HarmonyOS';

  @override
  Future<AppDirs> dirs() async {
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('getAppDirs');
    return AppDirs(
      files: (result?['filesDir'] as String?) ?? '',
      cache: (result?['cacheDir'] as String?) ?? '',
    );
  }

  @override
  Future<List<MediaFile>?> pickNative({
    required PickKind kind,
    required int maxCount,
  }) async {
    try {
      final List<Object?>? raw = await _channel.invokeListMethod<Object?>(
        'pickMedia',
        <String, Object?>{'kind': kind.name, 'maxCount': maxCount},
      );
      if (raw == null) return null;
      return raw
          .whereType<Map<Object?, Object?>>()
          .map((Map<Object?, Object?> e) => MediaFile(
                path: (e['path'] as String?) ?? '',
                name: (e['name'] as String?) ?? '',
                size: (e['size'] as num?)?.toInt() ?? 0,
              ))
          .where((MediaFile f) => f.path.isNotEmpty)
          .toList();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<LivePhotoPick?> pickLivePhoto() async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('pickLivePhoto');
      // 用户取消选择时原生返回 null
      if (raw == null) return null;
      final String imagePath = (raw['imagePath'] as String?) ?? '';
      final String videoPath = (raw['videoPath'] as String?) ?? '';
      if (imagePath.isEmpty || videoPath.isEmpty) return null;
      return LivePhotoPick(
        imagePath: imagePath,
        videoPath: videoPath,
        name: (raw['name'] as String?) ?? '',
      );
    } on MissingPluginException {
      return null; // 原生侧未注册，退回分别选择
    }
    // PlatformException 故意不吞：界面需要把「系统不支持 / 权限不足」告诉用户
  }

  @override
  Future<Uint8List?> read(String path) async {
    final Uint8List? data = await _channel
        .invokeMethod<Uint8List>('readFile', <String, Object?>{'path': path});
    return data;
  }

  @override
  Future<String?> writeTemp({required String name, required Uint8List bytes}) =>
      _channel.invokeMethod<String>('writeTempFile', <String, Object?>{
        'name': name,
        'bytes': bytes,
      });

  @override
  Future<String?> saveAs({required String name, required Uint8List bytes}) =>
      _channel.invokeMethod<String>('saveFile', <String, Object?>{
        'name': name,
        'bytes': bytes,
      });

  @override
  Future<String?> writeToDirectory({
    required String dir,
    required String name,
    required Uint8List bytes,
  }) async {
    try {
      return await _channel.invokeMethod<String>('writeToDirectory', <String, Object?>{
        'dir': dir,
        'name': name,
        'bytes': bytes,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<String?> saveToAlbum({
    required String imagePath,
    required String videoPath,
  }) async {
    try {
      return await _channel.invokeMethod<String>('saveToAlbum', <String, Object?>{
        'imagePath': imagePath,
        'videoPath': videoPath,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> clearTemp() async {
    try {
      await _channel.invokeMethod<void>('clearTemp');
    } on PlatformException {
      // 清理失败不影响主流程
    } on MissingPluginException {
      // 忽略
    }
  }
}

/// 桌面 / 其他平台实现。
class DesktopMediaGateway implements MediaGateway {
  DesktopMediaGateway();

  Directory? _root;

  @override
  bool get isNative => false;

  @override
  String get platformName {
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    return Platform.operatingSystem;
  }

  @override
  Future<AppDirs> dirs() async {
    final Directory root = await _appRoot();
    final Directory cache = Directory('${root.path}${Platform.pathSeparator}cache');
    if (!cache.existsSync()) cache.createSync(recursive: true);
    return AppDirs(files: root.path, cache: cache.path);
  }

  Future<Directory> _appRoot() async {
    if (_root != null) return _root!;
    String base;
    if (Platform.isWindows) {
      base = Platform.environment['LOCALAPPDATA'] ??
          Platform.environment['APPDATA'] ??
          Directory.current.path;
    } else if (Platform.isMacOS) {
      base = '${Platform.environment['HOME'] ?? Directory.current.path}/Library/Application Support';
    } else {
      base = Platform.environment['XDG_DATA_HOME'] ??
          '${Platform.environment['HOME'] ?? Directory.current.path}/.local/share';
    }
    final Directory dir =
        Directory('$base${Platform.pathSeparator}LivePhotoStudio');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _root = dir;
    return dir;
  }

  @override
  Future<List<MediaFile>?> pickNative({
    required PickKind kind,
    required int maxCount,
  }) async =>
      null; // 桌面端由界面层弹出内置文件浏览器

  @override
  Future<LivePhotoPick?> pickLivePhoto() async =>
      null; // 桌面端没有系统相册，只能分别选择图片与视频

  @override
  Future<Uint8List?> read(String path) async {
    final File file = File(path);
    if (!file.existsSync()) return null;
    return file.readAsBytes();
  }

  @override
  Future<String?> writeTemp({required String name, required Uint8List bytes}) async {
    final AppDirs dirs = await this.dirs();
    final Directory temp = Directory('${dirs.cache}${Platform.pathSeparator}tmp');
    if (!temp.existsSync()) temp.createSync(recursive: true);
    final File file = File('${temp.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  @override
  Future<String?> saveAs({
    required String name,
    required Uint8List bytes,
  }) async {
    // 桌面端由界面层弹出内置文件浏览器选择目录，这里不提供系统对话框
    return null;
  }

  @override
  Future<String?> writeToDirectory({
    required String dir,
    required String name,
    required Uint8List bytes,
  }) async {
    final Directory target = Directory(dir);
    if (!target.existsSync()) target.createSync(recursive: true);
    final File file = File('${target.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  @override
  Future<String?> saveToAlbum({
    required String imagePath,
    required String videoPath,
  }) async {
    return null;
  }

  @override
  Future<void> clearTemp() async {
    final AppDirs dirs = await this.dirs();
    final Directory temp = Directory('${dirs.cache}${Platform.pathSeparator}tmp');
    if (temp.existsSync()) {
      try {
        temp.deleteSync(recursive: true);
      } on FileSystemException {
        // 忽略
      }
    }
  }
}

/// 根据运行平台创建网关。
MediaGateway createMediaGateway() {
  if (Platform.operatingSystem == 'ohos') return OhosMediaGateway();
  return DesktopMediaGateway();
}
