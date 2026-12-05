// UI 预览渲染：把界面真实绘制成 PNG，便于人工检查排版。
//
// 默认跳过，需要显式开启：
//   LIVEPHOTO_PREVIEW=1 flutter test test/ui_preview_test.dart --update-goldens
//
// 之所以默认跳过：不同机器的字体渲染存在像素级差异，预览图不适合当作断言。
// 它的定位是「人眼预览」，产物写在 build/preview/ 下。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livephoto/platform/media_gateway.dart';
import 'package:livephoto/state/app_state.dart';
import 'package:livephoto/theme/app_theme.dart';
import 'package:livephoto/ui/home_shell.dart';

import 'imaging_fixtures.dart';

/// 预览用网关：read() 返回一张真实可解码的图片，
/// 这样图片工具页能渲染出「已选图」的完整形态。
class _PreviewGateway implements MediaGateway {
  _PreviewGateway({this.native = false});

  final bool native;

  @override
  bool get isNative => native;

  @override
  String get platformName => native ? 'HarmonyOS' : 'Windows';

  @override
  Future<AppDirs> dirs() async => const AppDirs(files: '.', cache: '.');

  @override
  Future<List<MediaFile>?> pickNative({
    required PickKind kind,
    required int maxCount,
  }) async =>
      <MediaFile>[
        MediaFile(path: '/preview/IMG_2026.jpg', name: 'IMG_2026.jpg', size: 2_486_000),
      ];

  @override
  Future<LivePhotoPick?> pickLivePhoto() async => null;

  @override
  Future<Uint8List?> read(String path) async =>
      photoWithExif(orientation: 1, width: 480, height: 360);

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

/// 一张预览图的配置。
class _Shot {
  const _Shot(
    this.name, {
    required this.mode,
    this.seed = 0,
    this.native = false,
    this.tool,
    this.topBarAction,
    this.loadImage = false,
    this.extraTaps = const <String>[],
  });

  final String name;
  final ThemeMode mode;
  final int seed;
  final bool native;

  /// 宫格首页上要打开的卡片标题。
  final String? tool;

  /// 首页 AppBar 上的动作按钮 tooltip。
  final String? topBarAction;

  /// 打开工具后是否点「选择图片」。
  final bool loadImage;

  final List<String> extraTaps;
}

String? _firstExisting(List<String> paths) {
  for (final String path in paths) {
    if (File(path).existsSync()) return path;
  }
  return null;
}

/// 找一个可用的中文字体，避免预览图里全是豆腐块。
String? _findCjkFont() => _firstExisting(<String>[
      r'C:\Windows\Fonts\simhei.ttf',
      r'C:\Windows\Fonts\Deng.ttf',
      r'C:\Windows\Fonts\msyh.ttc',
      '/System/Library/Fonts/PingFang.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    ]);

/// Material 图标字体。测试环境默认不加载它，图标会渲染成空方块，
/// 预览图就失去了参考价值，所以这里直接从 Flutter SDK 的缓存里取。
String? _findIconFont() {
  final String? root = Platform.environment['LIVEPHOTO_FLUTTER_ROOT'] ??
      Platform.environment['FLUTTER_ROOT'];
  return _firstExisting(<String>[
    if (root != null)
      '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    r'D:\ProgramFiles\flutter_ohos\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
    r'C:\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
  ]);
}

Future<void> _loadFont(String family, String path) async {
  final Uint8List bytes = File(path).readAsBytesSync();
  await (FontLoader(family)
        ..addFont(Future<ByteData>.value(ByteData.view(bytes.buffer))))
      .load();
}

/// 给 `WidgetStateProperty<TextStyle?>` 的每个状态补上字体。
WidgetStateProperty<TextStyle?>? _withFamily(
  WidgetStateProperty<TextStyle?>? source,
  String family,
) {
  if (source == null) return null;
  return WidgetStateProperty.resolveWith<TextStyle?>(
    (Set<WidgetState> states) =>
        source.resolve(states)?.copyWith(fontFamily: family),
  );
}

/// 让页面里的 `Image` 真的解码出来。
///
/// 图片解码是真实的异步工作，在 testWidgets 的伪时钟下不会完成，
/// 不处理的话预览图里所有缩略图都是空白（真机不受影响）。
Future<void> _settleImages(WidgetTester tester) async {
  final List<Element> elements = find.byType(Image).evaluate().toList();
  if (elements.isEmpty) return;
  await tester.runAsync(() async {
    for (final Element element in elements) {
      final Image image = element.widget as Image;
      await precacheImage(image.image, element);
    }
  });
  await tester.pumpAndSettle();
}

/// 点击某个文字；在长列表里找不到时往下滚，直到出现或滚到底。
Future<void> _tapMaybeScroll(WidgetTester tester, String text) async {
  for (int i = 0; i < 6 && find.text(text).evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -420));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  final bool enabled = Platform.environment['LIVEPHOTO_PREVIEW'] == '1';
  const List<_Shot> shots = <_Shot>[
    _Shot('01-home-light', mode: ThemeMode.light),
    _Shot('02-home-dark', mode: ThemeMode.dark),
    _Shot('03-home-harmony-dark', mode: ThemeMode.dark, native: true),
    _Shot('04-compose-dark', mode: ThemeMode.dark, tool: '导出动态照片'),
    _Shot('05-split-dark', mode: ThemeMode.dark, seed: 1, tool: '拆分动态照片'),
    _Shot(
      '06-convert-dark',
      mode: ThemeMode.dark,
      tool: '压缩与格式转换',
      loadImage: true,
    ),
    _Shot(
      '07-resize-dark',
      mode: ThemeMode.dark,
      tool: '尺寸与裁剪',
      loadImage: true,
      extraTaps: <String>['正方形 1:1'],
    ),
    _Shot(
      '08-exif-dark',
      mode: ThemeMode.dark,
      tool: 'EXIF 查看与清理',
      loadImage: true,
    ),
    _Shot(
      '09-watermark-dark',
      mode: ThemeMode.dark,
      tool: '加水印',
      loadImage: true,
    ),
    _Shot('10-settings-dark', mode: ThemeMode.dark, seed: 3, topBarAction: '设置'),
    _Shot(
      '11-format-guide-light',
      mode: ThemeMode.light,
      topBarAction: '容器格式说明',
    ),
  ];

  testWidgets('渲染界面预览图', (WidgetTester tester) async {
    String? family;
    final String? fontPath = _findCjkFont();
    if (fontPath != null) {
      family = 'PreviewCjk';
      await _loadFont(family, fontPath);
    }

    // 图标字体是尽力而为：找不到就退回原来的空方块，不影响排版检查。
    final String? iconPath = _findIconFont();
    if (iconPath != null) {
      await _loadFont('MaterialIcons', iconPath);
    }

    tester.view.physicalSize = const Size(1080, 2280);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);

    for (final _Shot shot in shots) {
      final AppState state = AppState(_PreviewGateway(native: shot.native))
        ..themeMode = shot.mode
        ..seedIndex = shot.seed;

      ThemeData theme = shot.mode == ThemeMode.dark
          ? AppTheme.dark(AppTheme.seeds[shot.seed].color)
          : AppTheme.light(AppTheme.seeds[shot.seed].color);
      if (family != null) {
        theme = theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: family),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: family),
          // AppBar 标题、导航栏文字、按钮文字用的是主题里显式写死的 TextStyle，
          // 不会被 textTheme.apply 波及，必须单独补字体，
          // 否则预览图里标题会是一排豆腐块。
          // （真机上这类样式没有 fontFamily，由系统字体兜底，不受影响。）
          appBarTheme: theme.appBarTheme.copyWith(
            titleTextStyle:
                theme.appBarTheme.titleTextStyle?.copyWith(fontFamily: family),
          ),
          navigationBarTheme: theme.navigationBarTheme.copyWith(
            labelTextStyle: _withFamily(
              theme.navigationBarTheme.labelTextStyle,
              family,
            ),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: theme.filledButtonTheme.style?.copyWith(
              textStyle: _withFamily(
                theme.filledButtonTheme.style?.textStyle,
                family,
              ),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: theme.outlinedButtonTheme.style?.copyWith(
              textStyle: _withFamily(
                theme.outlinedButtonTheme.style?.textStyle,
                family,
              ),
            ),
          ),
        );
      }

      // AppScope 必须在 MaterialApp **之上**：工具页是通过 Navigator 压栈打开的，
      // 而 Navigator 位于 MaterialApp 内部、home 之外，只有放在外面才能被
      // 压栈页面拿到。（app.dart 里也是这个层级。）
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          // 每张图都要换 key：否则上一次截图里压栈打开的工具页会被复用，
          // 后面的截图会停在旧路由上。
          key: ValueKey<String>('app-${shot.name}'),
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: HomeShell(key: ValueKey<String>(shot.name)),
        ),
      ));
      await tester.pumpAndSettle();

      if (shot.tool != null) {
        await tester.tap(find.text(shot.tool!));
        await tester.pumpAndSettle();
      } else if (shot.topBarAction != null) {
        await tester.tap(find.byTooltip(shot.topBarAction!));
        await tester.pumpAndSettle();
      }

      if (shot.loadImage) {
        await tester.tap(find.widgetWithText(FilledButton, '选择图片'));
        await tester.pumpAndSettle();
      }
      for (final String tap in shot.extraTaps) {
        await _tapMaybeScroll(tester, tap);
      }

      await _settleImages(tester);

      // 捕获整个 MaterialApp：工具页是通过 Navigator 压栈打开的，
      // 不属于 HomeShell 的子树，只截 HomeShell 会丢掉弹出来的那一页。
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../build/preview/${shot.name}.png'),
      );
    }
  }, skip: !enabled);
}
