// 命令行工具：无需图形界面即可验证核心逻辑。
//
//   dart run tool/livephoto_cli.dart info  <文件>
//   dart run tool/livephoto_cli.dart split <文件> [输出目录]
//   dart run tool/livephoto_cli.dart merge <图片> <视频> [输出文件]
//   dart run tool/livephoto_cli.dart scan  <目录>   [输出目录]
//
// 该入口只依赖 lib/core/ 下的纯 Dart 实现，可在任意平台运行。

import 'dart:io';

import 'package:livephoto/core/byte_utils.dart';
import 'package:livephoto/core/live_photo_engine.dart';
import 'package:livephoto/core/models.dart';
import 'package:livephoto/core/pairing.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stdout.writeln(_usage);
    exitCode = 2;
    return;
  }

  final String command = args[0];
  try {
    switch (command) {
      case 'info':
        _info(File(args[1]));
      case 'split':
        _split(File(args[1]), args.length > 2 ? args[2] : null);
      case 'merge':
        if (args.length < 3) {
          stdout.writeln('merge 需要同时指定图片与视频路径');
          exitCode = 2;
          return;
        }
        _merge(File(args[1]), File(args[2]), args.length > 3 ? args[3] : null);
      case 'scan':
        _scan(Directory(args[1]), args.length > 2 ? args[2] : null);
      default:
        stdout.writeln(_usage);
        exitCode = 2;
    }
  } on LivePhotoException catch (e) {
    stderr.writeln('处理失败：$e');
    exitCode = 1;
  } on FileSystemException catch (e) {
    stderr.writeln('文件访问失败：${e.message} (${e.path})');
    exitCode = 1;
  }
}

const String _usage = '''
动态照片命令行工具

  info  <文件>                     解析并打印单文件容器结构
  split <文件> [输出目录]          拆分为 .jpg + .mp4
  merge <图片> <视频> [输出文件]   合成为单个动态照片文件
  scan  <目录> [输出目录]          批量扫描目录并按同名规则合成
''';

void _info(File file) {
  final info = LivePhotoEngine.inspect(file.readAsBytesSync());
  stdout
    ..writeln('文件：${file.path}')
    ..writeln(info.summary);
  if (info.warnings.isNotEmpty) {
    stdout.writeln('提示：');
    for (final String w in info.warnings) {
      stdout.writeln('  - $w');
    }
  }
}

void _split(File file, String? outDir) {
  final SplitResult result = LivePhotoEngine.split(
    file.readAsBytesSync(),
    baseName: Pairing.stemOf(file.uri.pathSegments.last),
  );
  final String dir = outDir ?? file.parent.path;
  Directory(dir).createSync(recursive: true);

  final File image = File('$dir${Platform.pathSeparator}${result.imageName}');
  final File video = File('$dir${Platform.pathSeparator}${result.videoName}');
  image.writeAsBytesSync(result.imageBytes);
  video.writeAsBytesSync(result.videoBytes);

  stdout
    ..writeln('容器类型：${result.info.kind.label}')
    ..writeln('已写出图片：${image.path} (${ByteUtils.humanSize(result.imageBytes.length)})')
    ..writeln('已写出视频：${video.path} (${ByteUtils.humanSize(result.videoBytes.length)})');
  for (final String note in result.notes) {
    stdout.writeln('  · $note');
  }
}

void _merge(File image, File video, String? outFile) {
  final String base = Pairing.stemOf(image.uri.pathSegments.last);
  final MergeResult result = LivePhotoEngine.merge(
    imageBytes: image.readAsBytesSync(),
    videoBytes: video.readAsBytesSync(),
    outputBaseName: base,
  );
  final String target = outFile ??
      '${image.parent.path}${Platform.pathSeparator}${result.outputName}';
  File(target).writeAsBytesSync(result.bytes);

  stdout
    ..writeln('已写出单文件：$target (${ByteUtils.humanSize(result.size)})')
    ..writeln('容器类型：${result.info.kind.label}');
  for (final String note in result.notes) {
    stdout.writeln('  · $note');
  }
}

void _scan(Directory dir, String? outDir) {
  if (!dir.existsSync()) {
    stderr.writeln('目录不存在：${dir.path}');
    exitCode = 1;
    return;
  }
  final List<String> names = dir
      .listSync()
      .whereType<File>()
      .map((File f) => f.uri.pathSegments.last)
      .toList()
    ..sort();

  final String target = outDir ?? '${dir.path}${Platform.pathSeparator}output';
  Directory(target).createSync(recursive: true);

  int ok = 0;
  int skipped = 0;
  for (final MediaPair pair in Pairing.match(names)) {
    if (!pair.isPaired) {
      stdout.writeln('跳过 ${pair.imageName}（未找到同名视频）');
      skipped++;
      continue;
    }
    try {
      final MergeResult result = LivePhotoEngine.merge(
        imageBytes: File('${dir.path}${Platform.pathSeparator}${pair.imageName}')
            .readAsBytesSync(),
        videoBytes: File('${dir.path}${Platform.pathSeparator}${pair.videoName}')
            .readAsBytesSync(),
        outputBaseName: pair.baseName,
      );
      File('$target${Platform.pathSeparator}${result.outputName}')
          .writeAsBytesSync(result.bytes);
      stdout.writeln(
          '合成 ${pair.imageName} + ${pair.videoName} → ${result.outputName} '
          '(${ByteUtils.humanSize(result.size)})');
      ok++;
    } on LivePhotoException catch (e) {
      stdout.writeln('失败 ${pair.imageName}：$e');
    }
  }
  stdout.writeln('完成：成功 $ok，跳过 $skipped');
}
