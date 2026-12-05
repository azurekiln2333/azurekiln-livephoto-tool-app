import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:livephoto/core/jpeg_codec.dart';
import 'package:livephoto/core/models.dart';
import 'package:livephoto/imaging/imaging.dart';

import 'imaging_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('格式嗅探', () {
    test('按魔数认出常见格式', () async {
      expect(ImageCodec.sniffFormat(photo()), 'JPEG');
      expect(
        ImageCodec.sniffFormat(
          img.encodePng(img.Image(width: 8, height: 8, numChannels: 3)),
        ),
        'PNG',
      );
      expect(
        ImageCodec.sniffFormat(
          img.encodeBmp(img.Image(width: 8, height: 8, numChannels: 3)),
        ),
        'BMP',
      );
      expect(
        ImageCodec.sniffFormat(
          img.encodeTiff(img.Image(width: 8, height: 8, numChannels: 3)),
        ),
        'TIFF',
      );
      expect(
        ImageCodec.sniffFormat(
          img.encodeWebP(
            img.Image(width: 8, height: 8, numChannels: 3),
            lossless: false,
          ),
        ),
        'WebP',
      );
      expect(ImageCodec.sniffFormat(Uint8List.fromList(<int>[1, 2, 3, 4])), '未知');
    });

    test('扩展名 → 输出格式', () async {
      expect(OutputFormat.fromExtension('.jpg'), OutputFormat.jpeg);
      expect(OutputFormat.fromExtension('jpeg'), OutputFormat.jpeg);
      expect(OutputFormat.fromExtension('PNG'), OutputFormat.png);
      expect(OutputFormat.fromExtension('tif'), OutputFormat.tiff);
      expect(OutputFormat.fromExtension('heic'), isNull);
    });
  });

  group('解码与编码', () {
    test('JPEG 解码出正确尺寸', () async {
      final img.Image im = ImageCodec.decode(photo(width: 37, height: 21));
      expect(im.width, 37);
      expect(im.height, 21);
    });

    test('垃圾数据抛出可读的 ImagingException', () async {
      expect(
        () => ImageCodec.decode(Uint8List.fromList(List<int>.filled(64, 7))),
        throwsA(isA<ImagingException>()),
      );
      expect(() => ImageCodec.decode(Uint8List(0)), throwsA(isA<ImagingException>()));
    });

    test('JPEG → PNG / WebP / BMP / TIFF 都能被重新解码', () async {
      final Uint8List src = photo();
      for (final OutputFormat f in <OutputFormat>[
        OutputFormat.png,
        OutputFormat.webp,
        OutputFormat.bmp,
        OutputFormat.tiff,
      ]) {
        final ImagingResult r = await ImageOps.convert(src, ConvertSpec(format: f));
        expect(r.format, f, reason: '输出格式应为 ${f.label}');
        expect(r.outputName, endsWith('.${f.extension}'));
        final img.Image back = ImageCodec.decode(r.bytes);
        expect(back.width, 64);
        expect(back.height, 48);
      }
    });

    test('带透明通道的 PNG 转 JPEG 时压到白底，而不是变成黑块', () async {
      final img.Image png = img.Image(width: 8, height: 8, numChannels: 4);
      // 全透明（0,0,0,0）—— 直接编码成 JPEG 会得到一块黑
      for (final img.Pixel p in png) {
        p
          ..r = 0
          ..g = 0
          ..b = 0
          ..a = 0;
      }
      final ImagingResult r = await ImageOps.convert(
        img.encodePng(png),
        const ConvertSpec(format: OutputFormat.jpeg, quality: 100),
      );
      final img.Image back = ImageCodec.decode(r.bytes);
      final ({int r, int g, int b, int a}) c = px(back, 4, 4);
      expect(c.r, greaterThan(240));
      expect(c.g, greaterThan(240));
      expect(c.b, greaterThan(240));
    });

    test('动图只保留首帧', () async {
      final img.Image gif = img.Image(width: 16, height: 16, numChannels: 3);
      img.fill(gif, color: img.ColorRgb8(255, 0, 0));
      final img.Image second = img.Image(width: 16, height: 16, numChannels: 3);
      img.fill(second, color: img.ColorRgb8(0, 255, 0));
      gif.addFrame(second);

      final Uint8List bytes = img.encodeGif(gif);
      expect(ImageCodec.decode(bytes).numFrames, 2);

      final ImagingResult r = await ImageOps.convert(bytes, const ConvertSpec());
      expect(ImageCodec.decode(r.bytes).numFrames, 1);
      expect(r.notes.join(' '), contains('只保留首帧'));
    });

    test('质量参数影响 JPEG 体积', () async {
      final Uint8List src = photo(width: 200, height: 200, quality: 100);
      final int low =
          (await ImageOps.convert(src, const ConvertSpec(quality: 30))).size;
      final int high =
          (await ImageOps.convert(src, const ConvertSpec(quality: 95))).size;
      expect(low, lessThan(high));
    });
  });

  group('目标尺寸计算', () {
    test('按长边', () async {
      final ({int width, int height}) t = ImageOps.targetSize(
        4000,
        3000,
        const TransformSpec(resizeMode: ResizeMode.longestSide, resizeValue: 800),
      );
      expect(t.width, 800);
      expect(t.height, 600);
    });

    test('按宽度 / 按高度都保持比例', () async {
      expect(
        ImageOps.targetSize(
          4000,
          3000,
          const TransformSpec(resizeMode: ResizeMode.width, resizeValue: 1000),
        ),
        (width: 1000, height: 750),
      );
      expect(
        ImageOps.targetSize(
          4000,
          3000,
          const TransformSpec(resizeMode: ResizeMode.height, resizeValue: 750),
        ),
        (width: 1000, height: 750),
      );
    });

    test('按百分比 / 指定宽高', () async {
      expect(
        ImageOps.targetSize(
          4000,
          3000,
          const TransformSpec(resizeMode: ResizeMode.percent, percent: 25),
        ),
        (width: 1000, height: 750),
      );
      expect(
        ImageOps.targetSize(
          4000,
          3000,
          const TransformSpec(
            resizeMode: ResizeMode.exact,
            exactWidth: 640,
            exactHeight: 480,
          ),
        ),
        (width: 640, height: 480),
      );
    });

    test('竖图按长边缩放不会算错', () async {
      final ({int width, int height}) t = ImageOps.targetSize(
        3000,
        4000,
        const TransformSpec(resizeMode: ResizeMode.longestSide, resizeValue: 2000),
      );
      expect(t.width, 1500);
      expect(t.height, 2000);
    });

    test('不缩放时原样返回', () async {
      expect(
        ImageOps.targetSize(4000, 3000, const TransformSpec()),
        (width: 4000, height: 3000),
      );
    });
  });

  group('裁剪矩形计算', () {
    test('正方形裁剪横图时以高度为准并居中', () async {
      final ({int x, int y, int width, int height}) r = ImageOps.cropRect(
        4000,
        3000,
        const TransformSpec(cropMode: CropMode.square),
      );
      expect(r.width, 3000);
      expect(r.height, 3000);
      expect(r.x, 500);
      expect(r.y, 0);
    });

    test('正方形裁剪竖图时以宽度为准', () async {
      final ({int x, int y, int width, int height}) r = ImageOps.cropRect(
        3000,
        4000,
        const TransformSpec(cropMode: CropMode.square),
      );
      expect(r.width, 3000);
      expect(r.height, 3000);
      expect(r.x, 0);
      expect(r.y, 500);
    });

    test('16:9 裁剪的宽高比接近 16/9', () async {
      final ({int x, int y, int width, int height}) r = ImageOps.cropRect(
        3000,
        4000,
        const TransformSpec(cropMode: CropMode.ratio16x9),
      );
      expect(r.width / r.height, closeTo(16 / 9, 0.01));
      expect(r.width, 3000);
    });

    test('自定义区域会被夹进画布', () async {
      final ({int x, int y, int width, int height}) r = ImageOps.cropRect(
        100,
        100,
        const TransformSpec(
          cropMode: CropMode.custom,
          cropX: 90,
          cropY: -20,
          cropWidth: 40,
          cropHeight: 40,
        ),
      );
      expect(r.width, 40);
      expect(r.height, 40);
      expect(r.x, 60);
      expect(r.y, 0);
    });

    test('不裁剪时返回整图', () async {
      expect(
        ImageOps.cropRect(100, 50, const TransformSpec()),
        (x: 0, y: 0, width: 100, height: 50),
      );
    });
  });

  group('几何变换', () {
    test('旋转 90° 后宽高互换', () async {
      final ImagingResult r = await ImageOps.transform(
        photo(width: 64, height: 48),
        const TransformSpec(rotateDegrees: 90),
      );
      expect(r.width, 48);
      expect(r.height, 64);
      expect(ImageCodec.decode(r.bytes).width, 48);
    });

    test('正方形裁剪真的把结果裁成了正方形', () async {
      final ImagingResult r = await ImageOps.transform(
        photo(width: 64, height: 48),
        const TransformSpec(cropMode: CropMode.square),
      );
      expect(r.width, 48);
      expect(r.height, 48);
    });

    test('水平翻转把像素镜像过来', () async {
      final Uint8List src = photo(width: 64, height: 48);
      final img.Image before = ImageCodec.decode(src);
      final ({int r, int g, int b, int a}) leftBefore = px(before, 0, 0);
      final ({int r, int g, int b, int a}) rightBefore = px(before, 63, 0);

      final ImagingResult r = await ImageOps.transform(
        src,
        const TransformSpec(flipHorizontal: true),
      );
      final img.Image after = ImageCodec.decode(r.bytes);
      // 翻转后，左上角应接近原来的右上角
      expect((px(after, 0, 0).r - rightBefore.r).abs(), lessThan(12));
      expect((px(after, 63, 0).r - leftBefore.r).abs(), lessThan(12));
    });

    test('缩放后尺寸正确', () async {
      final ImagingResult r = await ImageOps.transform(
        photo(width: 200, height: 100),
        const TransformSpec(resizeMode: ResizeMode.longestSide, resizeValue: 100),
      );
      expect(r.width, 100);
      expect(r.height, 50);
      expect(r.notes.join(' '), contains('缩放为 100×50'));
    });

    test('默认不放大，并给出提示', () async {
      final ImagingResult r = await ImageOps.transform(
        photo(width: 64, height: 48),
        const TransformSpec(resizeMode: ResizeMode.longestSide, resizeValue: 2000),
      );
      expect(r.width, 64);
      expect(r.height, 48);
      expect(r.notes.join(' '), contains('跳过放大'));
    });

    test('显式允许放大时按请求放大', () async {
      final ImagingResult r = await ImageOps.transform(
        photo(width: 64, height: 48),
        const TransformSpec(
          resizeMode: ResizeMode.longestSide,
          resizeValue: 128,
          allowUpscale: true,
        ),
      );
      expect(r.width, 128);
      expect(r.height, 96);
    });

    test('「指定宽高」不受放大保护限制', () async {
      final ImagingResult r = await ImageOps.transform(
        photo(width: 64, height: 48),
        const TransformSpec(
          resizeMode: ResizeMode.exact,
          exactWidth: 100,
          exactHeight: 100,
        ),
      );
      expect(r.width, 100);
      expect(r.height, 100);
    });

    test('变换后默认清掉 EXIF（尺寸与方向都已过期）', () async {
      final Uint8List src = photoWithExif();
      expect(JpegCodec.readExif(src), isNotNull);
      final ImagingResult r = await ImageOps.transform(
        src,
        const TransformSpec(resizeMode: ResizeMode.longestSide, resizeValue: 32),
      );
      expect(JpegCodec.readExif(r.bytes), isNull);
      expect(r.notes.join(' '), contains('已清除原图 EXIF'));
    });

    test('keepExif 打开时保留元数据', () async {
      final Uint8List src = photoWithExif();
      final ImagingResult r = await ImageOps.transform(
        src,
        const TransformSpec(
          resizeMode: ResizeMode.longestSide,
          resizeValue: 32,
          keepExif: true,
        ),
      );
      expect(JpegCodec.readExif(r.bytes), isNotNull);
    });

    test('EXIF 方向 6 的照片在解码阶段就被摆正', () async {
      // orientation=6 表示「顺时针 90°」。package:image 的 JPEG 解码器会读掉
      // 方向标记并把像素直接烘焙好，所以 64×48 出来就是 48×64，
      // 后续所有几何计算都建立在「用户看到的那张图」上。
      final ImagingResult r = await ImageOps.transform(
        photoWithExif(orientation: 6, width: 64, height: 48),
        const TransformSpec(),
      );
      expect(r.width, 48);
      expect(r.height, 64);
    });
  });

  group('EXIF 解析', () {
    test('读出厂商 / 型号 / 时间 / 序列号 / 镜头 / GPS', () async {
      final ExifSummary? exif = JpegCodec.readExif(photoWithExif());
      expect(exif, isNotNull);
      expect(exif!.make, 'TestMake');
      expect(exif.model, 'TestModel');
      expect(exif.orientation, 6);
      expect(exif.serialNumber, 'SN123456');
      expect(exif.lensModel, 'TestLens 24-70');
      expect(exif.hasGps, isTrue);
      // EXIF 的时间格式是 2026:05:15 23:01:01，必须能归一化成 DateTime
      expect(exif.dateTimeOriginal, DateTime(2026, 5, 15, 23, 1, 1));
      expect(exif.bestDate, DateTime(2026, 5, 15, 23, 1, 1));
    });

    test('没有 GPS 时不报隐私字段', () async {
      final ExifSummary? exif = JpegCodec.readExif(photoWithExif(gps: false));
      expect(exif, isNotNull);
      expect(exif!.hasGps, isFalse);
      expect(exif.privacyFields, isNot(contains('GPS 定位')));
    });

    test('元数据行里出现定位提示与拍摄时间', () async {
      final ImageMeta meta = ImageMetaReader.read(photoWithExif());
      expect(meta.formatLabel, 'JPEG');
      expect(meta.hasExif, isTrue);
      expect(meta.exifBytes, greaterThan(0));
      final String joined =
          ImageMetaReader.rows(meta).map((MetaRow r) => '${r.label}=${r.value}').join('|');
      expect(joined, contains('定位信息=包含 GPS 坐标'));
      expect(joined, contains('拍摄时间=2026-05-15 23:01:01'));
      expect(joined, contains('设备型号=TestModel'));
    });

    test('无 EXIF 的图只给出基础信息', () async {
      final ImageMeta meta = ImageMetaReader.read(photo());
      expect(meta.hasExif, isFalse);
      expect(meta.exifBytes, 0);
      expect(ImageMetaReader.rows(meta).length, 3);
    });

    test('尺寸从文件头读出，不依赖 EXIF', () async {
      final ImageMeta meta = ImageMetaReader.read(photo(width: 37, height: 21));
      expect(meta.width, 37);
      expect(meta.height, 21);
    });
  });

  group('EXIF 清理（字节级）', () {
    test('清掉元数据但保留方向标记', () async {
      final Uint8List src = photoWithExif(orientation: 6);
      final ImagingResult r = await ExifTool.clean(src, const ExifCleanSpec());

      expect(JpegCodec.readExif(src)!.make, 'TestMake');
      final ExifSummary? after = JpegCodec.readExif(r.bytes);
      expect(after, isNotNull);
      expect(after!.orientation, 6);
      expect(after.make, isNull);
      expect(after.model, isNull);
      expect(after.serialNumber, isNull);
      expect(after.hasGps, isFalse);
      expect(after.dateTimeOriginal, isNull);
    });

    test('keepOrientation = false 时连方向一起清掉', () async {
      final Uint8List src = photoWithExif(orientation: 6);
      final ImagingResult r = await ExifTool.clean(
        src,
        const ExifCleanSpec(keepOrientation: false),
      );
      expect(JpegCodec.readExif(r.bytes), isNull);
      expect(JpegCodec.exifBytes(r.bytes), 0);
    });

    test('像素完全没被动过（字节级清理不重新编码）', () async {
      final Uint8List src = photoWithExif();
      final ImagingResult r = await ExifTool.clean(src, const ExifCleanSpec());
      final img.Image a = ImageCodec.decode(src);
      final img.Image b = ImageCodec.decode(r.bytes);
      expect(b.width, a.width);
      expect(b.height, a.height);
      for (int x = 0; x < a.width; x += 7) {
        expect(px(b, x, 3), px(a, x, 3));
      }
      expect(r.notes.join(' '), contains('未重新编码'));
      expect(r.size, lessThan(src.length));
    });

    test('方向为 1 时不会多塞一个无用的 EXIF 段', () async {
      final Uint8List src = photoWithExif(orientation: 1);
      final ImagingResult r = await ExifTool.clean(src, const ExifCleanSpec());
      expect(JpegCodec.exifBytes(r.bytes), 0);
    });

    test('构造的「只含方向」EXIF 段能被自己的解析器读回', () async {
      for (final int o in <int>[3, 6, 8]) {
        final Uint8List jpeg =
            JpegCodec.insertApp1(photo(), JpegCodec.buildOrientationOnlyExif(o));
        final ExifSummary? exif = JpegCodec.readExif(jpeg);
        expect(exif, isNotNull, reason: 'orientation=$o');
        expect(exif!.orientation, o);
        expect(exif.make, isNull);
        expect(exif.hasGps, isFalse);
      }
    });

    test('方向为 1（正常）时不构造多余的 EXIF 段', () async {
      // 解析器把「只有 orientation=1」视为没有有效信息，返回 null；
      // cleanMetadata 也据此跳过插入，避免平白多出 34 字节。
      final Uint8List jpeg = JpegCodec.insertApp1(
        photo(),
        JpegCodec.buildOrientationOnlyExif(1),
      );
      expect(JpegCodec.readExif(jpeg), isNull);
    });

    test('非 JPEG 明确拒绝，而不是悄悄改格式', () async {
      final Uint8List png =
          img.encodePng(img.Image(width: 8, height: 8, numChannels: 3));
      await expectLater(
        ExifTool.clean(png, const ExifCleanSpec()),
        throwsA(isA<ImagingException>()),
      );
    });
  });

  group('后台 isolate', () {
    test('走 isolate 的结果与同步实现逐字节一致', () async {
      final Uint8List src = photo(width: 120, height: 90);
      const ConvertSpec spec = ConvertSpec(format: OutputFormat.png);
      const TransformSpec geometry =
          TransformSpec(resizeMode: ResizeMode.longestSide, resizeValue: 60);

      final ImagingResult async =
          await ImageOps.convert(src, spec, baseName: 'a');
      final ImagingResult sync = ImageOps.convertSync(src, spec, baseName: 'a');
      expect(async.bytes, sync.bytes);
      expect(async.outputName, sync.outputName);
      expect(async.width, sync.width);

      final ImagingResult asyncGeom =
          await ImageOps.transform(src, geometry, baseName: 'b');
      final ImagingResult syncGeom =
          ImageOps.transformSync(src, geometry, baseName: 'b');
      expect(asyncGeom.bytes, syncGeom.bytes);
      expect(asyncGeom.notes, syncGeom.notes);
    });

    test('业务异常能穿过 isolate 原样抛回', () async {
      await expectLater(
        ImageOps.convert(
          Uint8List.fromList(List<int>.filled(64, 7)),
          const ConvertSpec(),
        ),
        throwsA(isA<ImagingException>()),
      );
    });

    test('offload 返回值与直接调用一致', () async {
      final int value = await offload(() => 6 * 7);
      expect(value, 42);
    });
  });

  group('水印', () {
    /// 造一张纯色覆盖层。
    img.Image overlay(int w, int h, img.Color c, {int alpha = 255}) {
      final img.Image im = img.Image(width: w, height: h, numChannels: 4);
      for (final img.Pixel p in im) {
        p
          ..r = c.r
          ..g = c.g
          ..b = c.b
          ..a = alpha;
      }
      return im;
    }

    test('右下角定位留出边距', () async {
      final img.Image canvas = img.Image(width: 100, height: 100, numChannels: 4);
      final img.Image mark = overlay(20, 10, img.ColorRgb8(255, 0, 0));
      Watermarker.place(
        canvas,
        mark,
        const WatermarkSpec(position: WatermarkPosition.bottomRight, margin: 0.1),
      );
      // margin = 100*0.1 = 10 → 覆盖层占据 x∈[70,90) y∈[80,90)
      expect(px(canvas, 75, 85).r, 255);
      expect(px(canvas, 69, 85).r, 0);
      expect(px(canvas, 91, 85).r, 0);
    });

    test('居中定位', () async {
      final img.Image canvas = img.Image(width: 100, height: 100, numChannels: 4);
      Watermarker.place(
        canvas,
        overlay(20, 20, img.ColorRgb8(0, 0, 255)),
        const WatermarkSpec(position: WatermarkPosition.center),
      );
      expect(px(canvas, 50, 50).b, 255);
      expect(px(canvas, 5, 5).b, 0);
    });

    test('左上越界时不会抛异常（compositeImage 只挡右下）', () async {
      final img.Image canvas = img.Image(width: 20, height: 20, numChannels: 4);
      expect(
        () => Watermarker.place(
          canvas,
          overlay(40, 40, img.ColorRgb8(255, 255, 255)),
          const WatermarkSpec(position: WatermarkPosition.bottomRight),
        ),
        returnsNormally,
      );
    });

    test('平铺会覆盖到多个位置', () async {
      final img.Image canvas = img.Image(width: 200, height: 200, numChannels: 4);
      Watermarker.tile(
        canvas,
        overlay(10, 6, img.ColorRgb8(255, 255, 255)),
        const WatermarkSpec(tile: true),
      );
      int painted = 0;
      for (final img.Pixel p in canvas) {
        if (p.r > 200) painted++;
      }
      expect(painted, greaterThan(100));
    });

    test('withOpacity 压低 alpha 而不是改颜色', () async {
      final img.Image mark = overlay(4, 4, img.ColorRgb8(200, 100, 50), alpha: 255);
      final img.Image dim = Watermarker.withOpacity(mark, 0.5);
      final ({int r, int g, int b, int a}) c = px(dim, 1, 1);
      expect(c.a, closeTo(127, 2));
      expect(c.r, 200);
      expect(c.g, 100);
      expect(c.b, 50);
    });

    test('3 通道的图片水印也能加透明度', () async {
      final img.Image rgb = img.Image(width: 4, height: 4, numChannels: 3);
      img.fill(rgb, color: img.ColorRgb8(10, 20, 30));
      final img.Image dim = Watermarker.withOpacity(rgb, 0.25);
      expect(dim.numChannels, 4);
      expect(px(dim, 1, 1).a, closeTo(64, 2));
    });

    test('文字水印能光栅化出带 alpha 的位图', () async {
      final RasterText raster = await rasterizeText(
        text: '测试 watermark 2026',
        fontSize: 48,
        colorValue: 0xFFFFFFFF,
      );
      expect(raster.width, greaterThan(50));
      expect(raster.height, greaterThan(20));
      expect(raster.rgba.length, raster.width * raster.height * 4);
      // 至少有一部分像素被画上了
      int opaque = 0;
      for (int i = 3; i < raster.rgba.length; i += 4) {
        if (raster.rgba[i] > 0) opaque++;
      }
      expect(opaque, greaterThan(0));
    });

    test('空文字直接报错', () async {
      expect(
        () => rasterizeText(text: '', fontSize: 24, colorValue: 0xFFFFFFFF),
        throwsA(isA<ImagingException>()),
      );
    });

    test('端到端：文字水印不改变画布尺寸', () async {
      final Uint8List src = photo(width: 200, height: 150);
      final ImagingResult r = await Watermarker.apply(
        src,
        const WatermarkSpec(text: '© 2026', scale: 0.12),
      );
      expect(r.width, 200);
      expect(r.height, 150);
      expect(r.outputName, endsWith('_wm.jpg'));
      final img.Image back = ImageCodec.decode(r.bytes);
      expect(back.width, 200);
      expect(back.height, 150);
      expect(r.notes.join(' '), contains('文字水印'));
    });

    test('端到端：图片水印贴到右下角', () async {
      final img.Image mark = img.Image(width: 40, height: 20, numChannels: 4);
      for (final img.Pixel p in mark) {
        p
          ..r = 0
          ..g = 0
          ..b = 0
          ..a = 255;
      }
      final Uint8List src = photo(width: 200, height: 150);
      final ImagingResult r = await Watermarker.apply(
        src,
        WatermarkSpec(
          kind: WatermarkKind.image,
          imageBytes: img.encodePng(mark),
          scale: 0.2,
          opacity: 1,
          position: WatermarkPosition.bottomRight,
        ),
      );
      expect(r.width, 200);
      expect(r.height, 150);
      final img.Image back = ImageCodec.decode(r.bytes);
      // 画布 200×150、短边 150、scale 0.2 → 覆盖层 60×30，
      // 边距 round(150×0.035)=5 → 占据 x∈[135,195) y∈[115,145)
      final ({int r, int g, int b, int a}) corner = px(back, 190, 140);
      expect(corner.r, lessThan(40));
      expect(corner.g, lessThan(40));
      expect(corner.b, lessThan(40));
      // 覆盖层之外应保持原样（右下角左上方向仍是渐变图）
      expect(px(back, 5, 5).b, greaterThan(100));
    });

    test('图片水印缺素材时报错', () async {
      await expectLater(
        Watermarker.apply(photo(), const WatermarkSpec(kind: WatermarkKind.image)),
        throwsA(isA<ImagingException>()),
      );
    });
  });
}
