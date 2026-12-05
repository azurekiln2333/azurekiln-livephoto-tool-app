import 'package:flutter/material.dart';

import '../ui/pages/compose_page.dart';
import '../ui/pages/convert_page.dart';
import '../ui/pages/exif_page.dart';
import '../ui/pages/resize_page.dart';
import '../ui/pages/split_page.dart';
import '../ui/pages/watermark_page.dart';

/// 工具分组。
enum ToolCategory {
  livePhoto('动态照片', '合成与拆分单文件动态照片'),
  image('图片工具', '压缩、裁剪、元数据、水印');

  const ToolCategory(this.label, this.description);

  final String label;
  final String description;
}

/// 卡片使用的 MD3 色调角色。用容器色而不是自定义颜色，
/// 这样切换主题色 / 深浅色时整页会自动跟着走。
enum ToolTone { primary, secondary, tertiary }

/// 一个工具条目的静态描述。
class ToolEntry {
  const ToolEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.category,
    required this.tone,
    required this.builder,
    this.badge,
  });

  /// 稳定标识，测试与埋点用。
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final ToolCategory category;
  final ToolTone tone;

  /// 右上角小标签，例如「鸿蒙」。
  final String? badge;

  final WidgetBuilder builder;

  /// 解析出 (容器色, 前景色)。
  (Color background, Color foreground) resolve(ColorScheme scheme) =>
      switch (tone) {
        ToolTone.primary => (scheme.primaryContainer, scheme.onPrimaryContainer),
        ToolTone.secondary => (
            scheme.secondaryContainer,
            scheme.onSecondaryContainer
          ),
        ToolTone.tertiary => (
            scheme.tertiaryContainer,
            scheme.onTertiaryContainer
          ),
      };
}

/// 全部工具。新增工具只需要在这里加一条，首页宫格会自动出现。
class ToolRegistry {
  const ToolRegistry._();

  static final List<ToolEntry> all = <ToolEntry>[
    ToolEntry(
      id: 'livephoto.export',
      title: '导出动态照片',
      subtitle: '把素材合成单个兼容文件',
      icon: Icons.auto_awesome_motion_rounded,
      category: ToolCategory.livePhoto,
      tone: ToolTone.primary,
      builder: (BuildContext context) => const ComposePage(),
    ),
    ToolEntry(
      id: 'livephoto.split',
      title: '拆分动态照片',
      subtitle: '取出封面图与视频',
      icon: Icons.call_split_rounded,
      category: ToolCategory.livePhoto,
      tone: ToolTone.secondary,
      builder: (BuildContext context) => const SplitPage(),
    ),
    ToolEntry(
      id: 'image.convert',
      title: '压缩与格式转换',
      subtitle: 'JPEG / PNG / WebP 互转，可调质量',
      icon: Icons.compress_rounded,
      category: ToolCategory.image,
      tone: ToolTone.tertiary,
      builder: (BuildContext context) => const ConvertPage(),
    ),
    ToolEntry(
      id: 'image.resize',
      title: '尺寸与裁剪',
      subtitle: '缩放、比例裁剪、旋转翻转',
      icon: Icons.crop_rotate_rounded,
      category: ToolCategory.image,
      tone: ToolTone.primary,
      builder: (BuildContext context) => const ResizePage(),
    ),
    ToolEntry(
      id: 'image.exif',
      title: 'EXIF 查看与清理',
      subtitle: '看清元数据，一键抹掉隐私',
      icon: Icons.privacy_tip_rounded,
      category: ToolCategory.image,
      tone: ToolTone.secondary,
      builder: (BuildContext context) => const ExifPage(),
    ),
    ToolEntry(
      id: 'image.watermark',
      title: '加水印',
      subtitle: '文字或图片，支持平铺',
      icon: Icons.branding_watermark_rounded,
      category: ToolCategory.image,
      tone: ToolTone.tertiary,
      builder: (BuildContext context) => const WatermarkPage(),
    ),
  ];

  static List<ToolEntry> byCategory(ToolCategory category) =>
      all.where((ToolEntry t) => t.category == category).toList();

  static ToolEntry? byId(String id) {
    for (final ToolEntry t in all) {
      if (t.id == id) return t;
    }
    return null;
  }
}
