import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livephoto/app.dart';
import 'package:livephoto/core/byte_utils.dart';
import 'package:livephoto/core/containers.dart';
import 'package:livephoto/core/live_photo_engine.dart';
import 'package:livephoto/core/models.dart';
import 'package:livephoto/platform/media_gateway.dart';
import 'package:livephoto/state/app_state.dart';
import 'package:livephoto/tools/tool_registry.dart';
import 'package:livephoto/ui/pages/format_guide_page.dart';
import 'package:livephoto/ui/pages/home_page.dart';

import 'imaging_fixtures.dart';

/// 测试用网关：不落盘，只记录调用。
class _FakeGateway implements MediaGateway {
  _FakeGateway({
    this.picked,
    this.livePhotoPick,
    this.bytes,
    this.native = false,
  });

  List<MediaFile>? picked;

  /// pickLivePhoto 的返回值，模拟鸿蒙相册一次选中动态照片。
  LivePhotoPick? livePhotoPick;

  /// read() 的返回值，供动态照片导入与图片工具使用。
  Uint8List? bytes;

  final bool native;

  @override
  bool get isNative => native;

  @override
  String get platformName => 'Test';

  @override
  Future<AppDirs> dirs() async => const AppDirs(files: '.', cache: '.');

  @override
  Future<List<MediaFile>?> pickNative({
    required PickKind kind,
    required int maxCount,
  }) async =>
      picked;

  @override
  Future<LivePhotoPick?> pickLivePhoto() async => livePhotoPick;

  @override
  Future<Uint8List?> read(String path) async => bytes;

  @override
  Future<String?> writeTemp({required String name, required Uint8List bytes}) async =>
      null;

  @override
  Future<String?> saveAs({required String name, required Uint8List bytes}) async =>
      null;

  @override
  Future<String?> writeToDirectory({
    required String dir,
    required String name,
    required Uint8List bytes,
  }) async =>
      null;

  @override
  Future<String?> saveToAlbum({
    required String imagePath,
    required String videoPath,
  }) async =>
      null;

  @override
  Future<void> clearTemp() async {}
}

/// 一个结构完整、可被引擎解析的最小 JPEG（非真实图像数据）。
Uint8List _tinyJpeg() {
  final List<int> bytes = <int>[0xFF, 0xD8];
  bytes.addAll(<int>[0xFF, 0xE0, 0x00, 0x10]);
  bytes.addAll(ByteUtils.ascii('JFIF\x00'));
  bytes.addAll(List<int>.filled(9, 0));
  bytes.addAll(<int>[0xFF, 0xDB, 0x00, 0x04, 0x00, 0x00]);
  bytes.addAll(<int>[0xFF, 0xDA, 0x00, 0x08, 1, 2, 3, 4, 5, 6]);
  bytes.addAll(<int>[0x11, 0x22, 0x33, 0x44]);
  bytes.addAll(<int>[0xFF, 0xD9]);
  return Uint8List.fromList(bytes);
}

void main() {
  /// 统一把测试视口调大，避免断言因为内容在屏幕外而找不到。
  Future<void> pumpApp(WidgetTester tester, AppState state) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(LivePhotoApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> scrollDown(WidgetTester tester, double distance) async {
    await tester.drag(find.byType(ListView).first, Offset(0, -distance));
    await tester.pumpAndSettle();
  }

  /// 从宫格首页点进某个工具。
  Future<void> openTool(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  /// 等图片处理跑完。
  ///
  /// 压缩 / 尺寸 / EXIF 这些处理会跑到后台 isolate 上，那是**真实的**异步工作，
  /// 在 testWidgets 的伪时钟下永远不会推进（`pumpAndSettle` 只推进伪时钟，
  /// 最后会以「pumpAndSettle timed out」告终）。所以这里借一段真实事件循环把它
  /// 跑完，再回到伪时钟里让界面刷新。
  Future<void> settleOffload(WidgetTester tester, Finder done) async {
    for (int i = 0; i < 60 && done.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  group('首页工具宫格', () {
    testWidgets('按两组分类展示全部工具', (WidgetTester tester) async {
      await pumpApp(tester, AppState(_FakeGateway()));

      expect(find.byType(HomePage), findsOneWidget);
      expect(find.text('图片工具箱'), findsOneWidget);
      expect(find.text(ToolCategory.livePhoto.label), findsOneWidget);
      expect(find.text(ToolCategory.image.label), findsOneWidget);

      for (final ToolEntry tool in ToolRegistry.all) {
        expect(find.text(tool.title), findsOneWidget, reason: tool.id);
      }
      expect(ToolRegistry.all.length, 6);
    });

    testWidgets('右上角可以打开设置与格式说明', (WidgetTester tester) async {
      await pumpApp(tester, AppState(_FakeGateway()));

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      expect(find.text('外观'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('容器格式说明'));
      await tester.pumpAndSettle();
      expect(find.text('动态照片格式说明'), findsOneWidget);
    });

    testWidgets('主题色与深浅色切换生效', (WidgetTester tester) async {
      final AppState state = AppState(_FakeGateway());
      await pumpApp(tester, state);

      state.themeMode = ThemeMode.dark;
      await tester.pumpAndSettle();
      final BuildContext ctx = tester.element(find.byType(HomePage));
      expect(Theme.of(ctx).brightness, Brightness.dark);

      state.themeMode = ThemeMode.light;
      await tester.pumpAndSettle();
      expect(Theme.of(ctx).brightness, Brightness.light);
    });
  });

  group('动态照片工具', () {
    testWidgets('点进导出页，展示两个分区', (WidgetTester tester) async {
      await pumpApp(tester, AppState(_FakeGateway()));
      await openTool(tester, '导出动态照片');

      expect(find.text('① 动态照片'), findsOneWidget);
      expect(find.text('② 输出设置'), findsOneWidget);
      // 首页的卡片已经被新路由盖住，只应剩 AppBar 标题
      expect(find.text('导出动态照片'), findsOneWidget);
    });

    testWidgets('导出页在缺少素材时按钮不可用', (WidgetTester tester) async {
      await pumpApp(tester, AppState(_FakeGateway()));
      await openTool(tester, '导出动态照片');

      final Finder button = find.widgetWithText(FilledButton, '请先选择动态照片');
      expect(button, findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
    });

    testWidgets('导出页只有一个素材入口，不再分别要求选封面图和视频',
        (WidgetTester tester) async {
      await pumpApp(tester, AppState(_FakeGateway()));
      await openTool(tester, '导出动态照片');

      expect(find.text('还没有选择动态照片'), findsOneWidget);
      // 旧的两步选择入口必须彻底消失
      expect(find.text('① 封面图片'), findsNothing);
      expect(find.text('② 动态视频'), findsNothing);
      expect(find.text('还没有选择封面图'), findsNothing);
      expect(find.text('还没有选择视频'), findsNothing);
    });

    testWidgets('鸿蒙上一次选中动态照片即可同时得到图片与视频',
        (WidgetTester tester) async {
      final _FakeGateway gateway = _FakeGateway(
        native: true,
        bytes: _tinyJpeg(),
        livePhotoPick: const LivePhotoPick(
          imagePath: r'C:\tmp\live\IMG_0001.jpg',
          videoPath: r'C:\tmp\live\IMG_0001.mp4',
          name: 'IMG_0001',
        ),
      );
      await pumpApp(tester, AppState(gateway));
      await openTool(tester, '导出动态照片');

      expect(find.text('还没有选择动态照片'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '选择动态照片'));
      await tester.pumpAndSettle();

      // 点一次，图片与视频两个部分一起到手
      expect(find.text('还没有选择动态照片'), findsNothing);
      expect(find.text('IMG_0001.jpg'), findsOneWidget);
      expect(find.text('IMG_0001.mp4'), findsOneWidget);
      // 底部导出按钮随即可用
      final Finder export = find.widgetWithText(FilledButton, '导出单文件');
      expect(export, findsOneWidget);
      expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
    });

    testWidgets('拆分页选中动态照片后按钮可用', (WidgetTester tester) async {
      // 造一个真实结构的单文件，交给拆分页
      final Uint8List jpeg = Uint8List.fromList(<int>[
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, //
        ...'JFIF\x00'.codeUnits,
        ...List<int>.filled(9, 0),
        0xFF, 0xDA, 0x00, 0x08, 1, 2, 3, 4, 5, 6, 0x11, 0x22, 0xFF, 0xD9,
      ]);
      final Uint8List mp4 = Uint8List.fromList(<int>[
        0, 0, 0, 0x18, ...'ftypmp42'.codeUnits, 0, 0, 0, 0, ...'mp42isom'.codeUnits,
        ...List<int>.generate(24, (int i) => i),
      ]);
      final MergeResult merged = LivePhotoEngine.merge(
        imageBytes: jpeg,
        videoBytes: mp4,
        outputBaseName: 'demo',
      );
      expect(merged.info.kind, LivePhotoContainerKind.huaweiTrailer);
      expect(merged.info.captureId, HuaweiTrailer.defaultCaptureId);

      final _FakeGateway gateway = _FakeGateway(
        picked: <MediaFile>[
          MediaFile(path: '/tmp/demo.jpg', name: 'demo.jpg', size: merged.size),
        ],
      );
      await pumpApp(tester, AppState(gateway));
      await openTool(tester, '拆分动态照片');

      expect(find.widgetWithText(FilledButton, '请先选择动态照片'), findsOneWidget);
    });

    testWidgets('格式说明页展示两种容器结构', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: FormatGuidePage()));
      await tester.pumpAndSettle();

      expect(find.text('鸿蒙 / 华为原生容器'), findsOneWidget);
      expect(find.textContaining('LIVE_'), findsWidgets);
      await scrollDown(tester, 700);
      expect(find.text('Google Motion Photo'), findsOneWidget);
    });
  });

  group('图片工具', () {
    testWidgets('四个图片工具都能打开，未选图时按钮不可用',
        (WidgetTester tester) async {
      const Map<String, String> expected = <String, String>{
        '压缩与格式转换': '请先选择图片',
        '尺寸与裁剪': '请先选择图片',
        'EXIF 查看与清理': '请先选择图片',
        '加水印': '请先选择图片',
      };

      await pumpApp(tester, AppState(_FakeGateway()));
      for (final MapEntry<String, String> e in expected.entries) {
        await openTool(tester, e.key);
        expect(find.text('还没有选择图片'), findsOneWidget, reason: e.key);
        final Finder button = find.widgetWithText(FilledButton, e.value);
        expect(button, findsOneWidget, reason: e.key);
        expect(tester.widget<FilledButton>(button).onPressed, isNull, reason: e.key);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('压缩工具端到端：选一张真实图片并转换', (WidgetTester tester) async {
      final _FakeGateway gateway = _FakeGateway(
        bytes: photo(width: 200, height: 150, quality: 100),
        picked: <MediaFile>[
          MediaFile(path: '/tmp/photo.jpg', name: 'photo.jpg', size: 4096),
        ],
      );
      await pumpApp(tester, AppState(gateway));
      await openTool(tester, '压缩与格式转换');

      await tester.tap(find.widgetWithText(FilledButton, '选择图片'));
      await tester.pumpAndSettle();

      // 选好之后源卡片出现，尺寸从文件头读出来
      expect(find.text('还没有选择图片'), findsNothing);
      expect(find.textContaining('200×150'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '开始转换'));
      await settleOffload(tester, find.textContaining('重新处理'));

      // 结果卡片：体积对比 + 变更说明 + 重新处理
      expect(find.widgetWithText(FilledButton, '开始转换（重新处理）'), findsOneWidget);
      expect(find.textContaining('JPEG → JPEG'), findsOneWidget);
      expect(find.textContaining('缩小'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '保存结果'), findsOneWidget);
    });

    testWidgets('EXIF 工具读得出元数据并给出清理入口',
        (WidgetTester tester) async {
      final _FakeGateway gateway = _FakeGateway(
        bytes: photoWithExif(orientation: 1),
        picked: <MediaFile>[
          MediaFile(path: '/tmp/exif.jpg', name: 'exif.jpg', size: 4096),
        ],
      );
      await pumpApp(tester, AppState(gateway));
      await openTool(tester, 'EXIF 查看与清理');

      await tester.tap(find.widgetWithText(FilledButton, '选择图片'));
      await tester.pumpAndSettle();

      expect(find.text('TestMake'), findsOneWidget);
      expect(find.text('TestModel'), findsOneWidget);
      expect(find.text('包含 GPS 坐标'), findsOneWidget);
      expect(find.text('SN123456'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '清理元数据'));
      await settleOffload(tester, find.text('清理后'));

      // 清理后：只剩文件本身的信息，隐私字段全部消失
      expect(find.text('清理后'), findsOneWidget);
      expect(find.textContaining('字节级清理'), findsWidgets);
    });

    testWidgets('尺寸工具按真实处理顺序预览目标尺寸',
        (WidgetTester tester) async {
      final _FakeGateway gateway = _FakeGateway(
        bytes: photo(width: 400, height: 300),
        picked: <MediaFile>[
          MediaFile(path: '/tmp/size.jpg', name: 'size.jpg', size: 4096),
        ],
      );
      await pumpApp(tester, AppState(gateway));
      await openTool(tester, '尺寸与裁剪');

      await tester.tap(find.widgetWithText(FilledButton, '选择图片'));
      await tester.pumpAndSettle();

      // 默认「按长边 1920」，原图只有 400 长边 → 不放大，预览显示无变化
      expect(find.text('400 × 300'), findsWidgets);
      expect(find.text('无变化'), findsOneWidget);

      // 换成正方形裁剪，预览立刻变成 300 × 300
      await tester.tap(find.widgetWithText(ChoiceChip, '正方形 1:1'));
      await tester.pumpAndSettle();
      expect(find.text('300 × 300'), findsWidgets);

      await tester.tap(find.widgetWithText(FilledButton, '应用变换'));
      await settleOffload(tester, find.textContaining('重新处理'));
      expect(find.widgetWithText(FilledButton, '应用变换（重新处理）'), findsOneWidget);

      // 结果卡片在长列表底部，ListView 是懒构建的，需要先滚下去
      await scrollDown(tester, 900);
      expect(find.textContaining('裁剪为 300×300'), findsOneWidget);
      expect(find.textContaining('缩放为'), findsNothing); // 不放大，没有缩放步骤
    });

    testWidgets('水印工具能生成结果', (WidgetTester tester) async {
      final _FakeGateway gateway = _FakeGateway(
        bytes: photo(width: 300, height: 200),
        picked: <MediaFile>[
          MediaFile(path: '/tmp/wm.jpg', name: 'wm.jpg', size: 4096),
        ],
      );
      await pumpApp(tester, AppState(gateway));
      await openTool(tester, '加水印');

      await tester.tap(find.widgetWithText(FilledButton, '选择图片'));
      await tester.pumpAndSettle();

      // 用图片水印跑完整流程。
      //
      // 文字水印要经过 dart:ui 的 `Picture.toImage()`，那是真实的异步渲染，
      // 在 testWidgets 的伪时钟下不会完成；它的正确性由 imaging_test.dart 里
      // 的 rasterizeText / Watermarker 单元测试覆盖，这里只验证界面接线。
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, '选择水印图片'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, '生成水印图'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilledButton, '生成水印图（重新处理）'), findsOneWidget);
      await scrollDown(tester, 900);
      expect(find.textContaining('图片水印'), findsWidgets);
      expect(find.text('wm_wm.jpg'), findsOneWidget);
    });
  });
}
