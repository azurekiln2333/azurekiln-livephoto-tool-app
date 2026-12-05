import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:livephoto/core/byte_utils.dart';
import 'package:livephoto/core/containers.dart';
import 'package:livephoto/core/jpeg_codec.dart';
import 'package:livephoto/core/live_photo_engine.dart';
import 'package:livephoto/core/models.dart';
import 'package:livephoto/core/pairing.dart';

/// 参考项目里的真实设备样本目录（可选）。
///
/// 存在时会跑「逐字节对照」级别的回归测试；不存在时只跑合成样本测试，
/// 保证在任何机器上 `flutter test` 都能通过。
Directory? _findSampleRoot() {
  final List<String> candidates = <String>[
    Platform.environment['LIVE_PHOTO_SAMPLES'] ?? '',
    r'D:\MyNewProject\LivePhotosSpilt\sample',
    '/Users/shared/LivePhotosSpilt/sample',
  ];
  for (final String path in candidates) {
    if (path.isEmpty) continue;
    final Directory dir = Directory(path);
    if (dir.existsSync()) return dir;
  }
  return null;
}

/// 构造一个结构合法的最小 JPEG（含 APP0 + SOS + 熵数据 + EOI）。
Uint8List _tinyJpeg({int padding = 0}) {
  final List<int> bytes = <int>[0xFF, 0xD8];
  bytes.addAll(<int>[0xFF, 0xE0, 0x00, 0x10]);
  bytes.addAll(ByteUtils.ascii('JFIF\x00'));
  bytes.addAll(List<int>.filled(9, 0));
  bytes.addAll(<int>[0xFF, 0xDB, 0x00, 0x04, 0x00, 0x00]);
  bytes.addAll(<int>[0xFF, 0xDA, 0x00, 0x08, 1, 2, 3, 4, 5, 6]);
  bytes.addAll(<int>[0x11, 0x22, 0x33, 0x44]);
  bytes.addAll(List<int>.filled(padding, 0x5A));
  bytes.addAll(<int>[0xFF, 0xD9]);
  return Uint8List.fromList(bytes);
}

/// 构造一个带 ftyp 的最小 MP4。
Uint8List _tinyMp4({int payload = 32}) {
  final List<int> bytes = <int>[0, 0, 0, 0x18];
  bytes.addAll(ByteUtils.ascii('ftypmp42'));
  bytes.addAll(<int>[0, 0, 0, 0]);
  bytes.addAll(ByteUtils.ascii('mp42isom'));
  bytes.addAll(List<int>.generate(payload, (int i) => (i * 7) & 0xFF));
  return Uint8List.fromList(bytes);
}

void main() {
  final Directory? sampleRoot = _findSampleRoot();

  group('JPEG 结构解析', () {
    test('定位 EOI 并遍历段', () {
      final Uint8List jpeg = _tinyJpeg();
      expect(JpegCodec.isJpeg(jpeg), isTrue);
      expect(JpegCodec.findImageEnd(jpeg), jpeg.length);
      final List<JpegSegment> segments = JpegCodec.scanSegments(jpeg);
      expect(segments.first.markerName, 'APP0');
      expect(segments.map((JpegSegment s) => s.markerName), contains('SOS'));
    });

    test('熵编码数据里出现 FF D9 时仍取最后一个 EOI', () {
      final Uint8List jpeg = _tinyJpeg(padding: 8);
      final Uint8List withFakeEoi = ByteUtils.concat(<List<int>>[
        ByteUtils.view(jpeg, 0, jpeg.length - 2),
        ByteUtils.ascii('padding'),
        <int>[0xFF, 0xD9],
      ]);
      expect(JpegCodec.findImageEnd(withFakeEoi), withFakeEoi.length);
    });

    test('后面拼接了含 FF D9 的视频时，必须限定范围才能取到真正的 EOI', () {
      // MP4 码流没有字节填充，天然可能包含 FF D9。
      // 对整个文件做「找最后一个 FF D9」会命中视频内部，得到偏大的错误偏移，
      // 所以 findImageEnd 必须配合 limit 使用（先由描述符算出图片边界）。
      final Uint8List jpeg = _tinyJpeg();
      final Uint8List fakeVideo = ByteUtils.concat(<List<int>>[
        ByteUtils.ascii('\x00\x00\x00\x20ftypmp42'),
        <int>[0x00, 0x11, 0xFF, 0xD9, 0x22, 0x33],
        ByteUtils.ascii('tail'),
      ]);
      final Uint8List whole = ByteUtils.concat(<List<int>>[jpeg, fakeVideo]);

      expect(JpegCodec.findImageEnd(whole), greaterThan(jpeg.length));
      expect(JpegCodec.findImageEnd(whole, limit: jpeg.length), jpeg.length);
    });

    test('XMP 段的插入与移除', () {
      final Uint8List jpeg = _tinyJpeg();
      final Uint8List withXmp =
          JpegCodec.insertApp1(jpeg, MotionPhotoXmp.buildApp1Payload(1234));
      expect(withXmp.length, greaterThan(jpeg.length));
      expect(JpegCodec.readXmp(withXmp), contains('MotionPhoto'));
      final Uint8List stripped = JpegCodec.stripXmp(withXmp);
      expect(stripped, orderedEquals(jpeg));
    });
  });

  group('容器元数据', () {
    test('鸿蒙 trailer 编码 / 解码', () {
      final HuaweiTrailer trailer =
          HuaweiTrailer(captureId: '671:503', videoSize: 8060540);
      final Uint8List encoded = trailer.encode();
      expect(encoded.length, HuaweiTrailer.byteLength);
      expect(
        ByteUtils.readFixedAscii(encoded, 0, 20),
        '671:503',
      );
      expect(
        ByteUtils.readFixedAscii(encoded, 20, 20),
        'LIVE_8060540',
      );
    });

    test('XMP 视频长度解析（现代 Container 格式）', () {
      final String xmp = MotionPhotoXmp.buildXml(4096);
      expect(MotionPhotoXmp.declaresMotionPhoto(xmp), isTrue);
      expect(MotionPhotoXmp.parseVideoLength(xmp), 4096);
    });

    test('XMP 视频长度解析（早期 MicroVideo 格式）', () {
      const String legacy =
          '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF>'
          '<rdf:Description xmlns:GCamera="http://ns.google.com/photos/1.0/camera/" '
          'GCamera:MicroVideo="1" GCamera:MicroVideoOffset="2048"/>'
          '</rdf:RDF></x:xmpmeta>';
      expect(MotionPhotoXmp.parseVideoLength(legacy), 2048);
      expect(MotionPhotoXmp.describesLivePhoto(legacy), isTrue);
    });
  });

  group('合成 / 拆分往返', () {
    test('双格式兼容输出可被自身解析', () {
      final Uint8List jpeg = _tinyJpeg();
      final Uint8List mp4 = _tinyMp4();
      final MergeResult merged = LivePhotoEngine.merge(
        imageBytes: jpeg,
        videoBytes: mp4,
        outputBaseName: 'demo',
      );
      expect(merged.outputName, 'demo.jpg');
      expect(merged.info.kind, LivePhotoContainerKind.huaweiTrailer);
      expect(merged.info.videoSize, mp4.length);
      expect(merged.info.xmp, contains('MotionPhoto'));
      expect(merged.info.captureId, HuaweiTrailer.defaultCaptureId);
    });

    test('拆分可完整还原图片与视频', () {
      final Uint8List jpeg = _tinyJpeg();
      final Uint8List mp4 = _tinyMp4();
      final MergeResult merged = LivePhotoEngine.merge(
        imageBytes: jpeg,
        videoBytes: mp4,
        outputBaseName: 'demo',
      );
      final SplitResult split = LivePhotoEngine.split(merged.bytes, baseName: 'demo');
      // 合成时会写入 XMP 元数据段，剥离元数据后应与原始封面图逐字节一致
      expect(JpegCodec.stripXmp(split.imageBytes), orderedEquals(jpeg));
      expect(split.videoBytes, orderedEquals(mp4));
    });

    test('仅鸿蒙 / 仅 Google 两种策略分别只写一种元数据', () {
      final Uint8List jpeg = _tinyJpeg();
      final Uint8List mp4 = _tinyMp4();

      final MergeResult huawei = LivePhotoEngine.merge(
        imageBytes: jpeg,
        videoBytes: mp4,
        outputBaseName: 'huawei',
        options: const MergeOptions(strategy: ContainerStrategy.huaweiOnly),
      );
      expect(huawei.info.kind, LivePhotoContainerKind.huaweiTrailer);
      expect(huawei.info.xmp, isNull);

      final MergeResult google = LivePhotoEngine.merge(
        imageBytes: jpeg,
        videoBytes: mp4,
        outputBaseName: 'google',
        options: const MergeOptions(strategy: ContainerStrategy.googleOnly),
      );
      expect(google.info.kind, LivePhotoContainerKind.googleMotionPhoto);
      expect(google.info.videoSize, mp4.length);
      final SplitResult split = LivePhotoEngine.split(google.bytes);
      expect(split.videoBytes, orderedEquals(mp4));
      expect(JpegCodec.stripXmp(split.imageBytes), orderedEquals(jpeg));
    });

    test('输入非法时抛出可读的业务异常', () {
      expect(
        () => LivePhotoEngine.merge(
          imageBytes: ByteUtils.ascii('not a jpeg'),
          videoBytes: _tinyMp4(),
          outputBaseName: 'x',
        ),
        throwsA(isA<LivePhotoException>()),
      );
      expect(
        () => LivePhotoEngine.merge(
          imageBytes: _tinyJpeg(),
          videoBytes: ByteUtils.ascii('not a video'),
          outputBaseName: 'x',
        ),
        throwsA(isA<LivePhotoException>()),
      );
      expect(
        () => LivePhotoEngine.split(_tinyJpeg()),
        throwsA(isA<LivePhotoException>()),
      );
    });

    test('源图本身是动态照片时会自动剥离内嵌视频', () {
      final Uint8List jpeg = _tinyJpeg();
      final Uint8List mp4 = _tinyMp4();
      final MergeResult first = LivePhotoEngine.merge(
        imageBytes: jpeg,
        videoBytes: mp4,
        outputBaseName: 'first',
      );
      final MergeResult second = LivePhotoEngine.merge(
        imageBytes: first.bytes,
        videoBytes: _tinyMp4(payload: 64),
        outputBaseName: 'second',
      );
      final SplitResult split = LivePhotoEngine.split(second.bytes);
      expect(split.videoBytes.length, _tinyMp4(payload: 64).length);
      expect(JpegCodec.stripXmp(split.imageBytes), orderedEquals(jpeg));
    });
  });

  group('配对规则', () {
    test('同名与 _HEVC 后缀都能配对', () {
      final List<MediaPair> pairs = Pairing.match(<String>[
        'IMG_001.jpg',
        'IMG_001.mp4',
        'IMG_002.JPG',
        'IMG_002_HEVC.MP4',
        'IMG_003.jpg',
        'other.txt',
      ]);
      expect(pairs.length, 3);
      expect(pairs[0].videoName, 'IMG_001.mp4');
      expect(pairs[1].videoName, 'IMG_002_HEVC.MP4');
      expect(pairs[2].isPaired, isFalse);
    });
  });

  group('真实设备样本回归', () {
    test('鸿蒙实况照片可被识别并逐字节拆分', () {
      if (sampleRoot == null) {
        markTestSkipped('未找到真实样本目录，已跳过');
        return;
      }
      final Directory source = Directory('${sampleRoot.path}/HarmonyOS4/Source');
      final Directory expected =
          Directory('${sampleRoot.path}/HarmonyOS4/SplitOutput');
      final File input = File('${source.path}/IMG_20260515_230101.jpg');
      if (!input.existsSync()) {
        markTestSkipped('样本文件不存在，已跳过');
        return;
      }

      final Uint8List bytes = input.readAsBytesSync();
      final LivePhotoInfo info = LivePhotoEngine.inspect(bytes);
      expect(info.kind, LivePhotoContainerKind.huaweiTrailer);
      expect(info.totalSize, 12184496);
      expect(info.videoSize, 8060540);
      expect(info.imageSize, 4123916);
      expect(info.captureId, '671:503');
      expect(info.extrasSize, 1208);
      expect(info.warnings, isEmpty);

      final SplitResult split =
          LivePhotoEngine.split(bytes, baseName: 'IMG_20260515_230101');

      // 与 Python 参考实现的输出逐字节一致
      final File expectedJpg =
          File('${expected.path}/IMG_20260515_230101.jpg');
      final File expectedMp4 =
          File('${expected.path}/IMG_20260515_230101.mp4');
      if (expectedJpg.existsSync()) {
        expect(split.imageBytes, orderedEquals(expectedJpg.readAsBytesSync()),
            reason: '拆分出的 JPEG 应与参考实现一致');
      }
      if (expectedMp4.existsSync()) {
        expect(split.videoBytes, orderedEquals(expectedMp4.readAsBytesSync()),
            reason: '拆分出的 MP4 应与参考实现一致');
      }
    });

    test('多个鸿蒙样本都能解析出正确的容器边界', () {
      if (sampleRoot == null) {
        markTestSkipped('未找到真实样本目录，已跳过');
        return;
      }
      final List<String> paths = <String>[
        '${sampleRoot.path}/HarmonyOS2/Source/IMG_20260523_030803.jpg',
        '${sampleRoot.path}/HarmonyOS6/CloudSource/IMG_20260522_152508.jpg',
      ];
      int checked = 0;
      for (final String path in paths) {
        final File f = File(path);
        if (!f.existsSync()) continue;
        final Uint8List bytes = f.readAsBytesSync();
        final LivePhotoInfo info = LivePhotoEngine.inspect(bytes);
        expect(info.kind, LivePhotoContainerKind.huaweiTrailer, reason: path);
        expect(info.videoOffset + info.videoSize + 40, bytes.length,
            reason: '图片 + 视频 + 40 字节 trailer 应正好等于文件长度');
        expect(LivePhotoEngine.looksLikeVideo(
            ByteUtils.view(bytes, info.videoOffset, info.videoOffset + 12)), isTrue);

        final SplitResult split = LivePhotoEngine.split(bytes, baseName: 'x');
        expect(split.imageBytes.length, info.imageSize);
        expect(split.videoBytes.length, info.videoSize);
        checked++;
      }
      expect(checked, greaterThan(0), reason: '至少应验证一个样本');
    });

    test('真实样本拆分后再合成可再次拆回原样（往返一致）', () {
      if (sampleRoot == null) {
        markTestSkipped('未找到真实样本目录，已跳过');
        return;
      }
      final Directory source = Directory('${sampleRoot.path}/HarmonyOS4/Source');
      final File input = File('${source.path}/IMG_20260515_230101.jpg');
      if (!input.existsSync()) {
        markTestSkipped('样本文件不存在，已跳过');
        return;
      }

      final Uint8List bytes = input.readAsBytesSync();
      final SplitResult first = LivePhotoEngine.split(bytes, baseName: 'round');
      final MergeResult merged = LivePhotoEngine.merge(
        imageBytes: first.imageBytes,
        videoBytes: first.videoBytes,
        outputBaseName: 'round',
      );
      final SplitResult second =
          LivePhotoEngine.split(merged.bytes, baseName: 'round');

      expect(second.videoBytes, orderedEquals(first.videoBytes));
      // 重新合成会替换 XMP 段，剥离元数据后图片部分（像素 + EXIF + EOI 之后的 ctrace 附加数据）
      // 应逐字节回到拆分结果，说明往返无损。
      final Uint8List imageA = JpegCodec.stripXmp(first.imageBytes);
      final Uint8List imageB = JpegCodec.stripXmp(second.imageBytes);
      expect(imageB, orderedEquals(imageA), reason: '往返后图片部分应逐字节无损');

      // 合成后的结构应保持 trailer 位置不变
      expect(merged.info.videoSize, first.videoBytes.length);
      // 拆分后的图片已不含 trailer，采集标识回落到默认值
      expect(merged.info.captureId, HuaweiTrailer.defaultCaptureId);
    });

    test('样本中的 EXIF 可被读取', () {
      if (sampleRoot == null) {
        markTestSkipped('未找到真实样本目录，已跳过');
        return;
      }
      final File input = File(
          '${sampleRoot.path}/HarmonyOS4/Source/IMG_20260515_230101.jpg');
      if (!input.existsSync()) {
        markTestSkipped('样本文件不存在，已跳过');
        return;
      }
      final ExifSummary? exif = JpegCodec.readExif(input.readAsBytesSync());
      expect(exif, isNotNull);
      expect(exif!.make, 'HUAWEI');
      expect(exif.bestDate, isNotNull);
      // 文件名 IMG_20260515_230101 与 EXIF 拍摄时间一致
      expect(exif.dateTimeOriginal, DateTime(2026, 5, 15, 23, 1, 1));
      expect(exif.imageWidth, isNotNull);
      expect(exif.imageHeight, isNotNull);
    });
  });
}
