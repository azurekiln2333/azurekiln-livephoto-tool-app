import 'package:flutter/material.dart';

import '../widgets/common.dart';

/// 格式说明页：把动态照片单文件的字节结构讲清楚。
class FormatGuidePage extends StatelessWidget {
  const FormatGuidePage({super.key});

  static const String _huaweiLayout = '''
┌──────────────────────────────────────┐
│ JPEG 图像（SOI … EOI）                │
├──────────────────────────────────────┤
│ 填充 + ctrace / DfxData 元数据盒       │  ← 可选的厂商附加数据
├──────────────────────────────────────┤
│ MP4 视频（ftyp …）                    │
├──────────────────────────────────────┤
│ 40 字节 trailer                       │
│   偏移 0  : 采集标识，20 字节空格补齐    │
│   偏移 20 : "LIVE_" + MP4 字节数        │
└──────────────────────────────────────┘''';

  static const String _googleLayout = '''
┌──────────────────────────────────────┐
│ SOI                                   │
│ APP1 段（XMP）                        │
│   GCamera:MotionPhoto = "1"           │
│   Item:Semantic = "MotionPhoto"       │
│   Item:Length   = 视频字节数            │
├──────────────────────────────────────┤
│ JPEG 其余段 + 扫描数据 + EOI           │
├──────────────────────────────────────┤
│ MP4 视频（无 trailer）                 │
└──────────────────────────────────────┘''';

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('动态照片格式说明')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: <Widget>[
          _paragraph(
            context,
            '动态照片（Live Photo / Motion Photo）的本质是一个「容器文件」：'
            '把一张静态图和一段短视频塞进同一个文件里，再写一点元数据告诉系统'
            '「这个文件里还有视频、视频从哪开始」。不同生态的元数据写法不同，'
            '所以同一个需求会有好几种格式。',
          ),
          const SizedBox(height: 16),

          SectionCard(
            title: '鸿蒙 / 华为原生容器',
            subtitle: 'HarmonyOS 相册识别的格式，本工具默认输出',
            icon: Icons.phone_android_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _code(scheme, _huaweiLayout),
                const SizedBox(height: 12),
                _bullet(context, '系统相册靠末尾 20 字节的 LIVE_<数字> 反推视频长度：'
                    '图片长度 = 文件长度 − 视频长度 − 40。'),
                _bullet(context, '因此只要这三段字节的位置和长度对得上，'
                    '合成出来的单文件就会被识别为动态照片，不需要任何私有接口。'),
                _bullet(context, 'EOI 之后、视频之前可以带 ctrace / DfxData 等厂商元数据盒，'
                    '本工具在源图已带这些数据时会原样保留。'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: 'Google Motion Photo',
            subtitle: 'Google 相册 / 微软相册识别的格式',
            icon: Icons.cloud_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _code(scheme, _googleLayout),
                const SizedBox(height: 12),
                _bullet(context, '视频长度写在 JPEG 的 APP1 XMP 段里，'
                    '视频本身没有任何尾部标记。'),
                _bullet(context, '早期版本用 GCamera:MicroVideoOffset 记录长度，'
                    '本工具也能识别并拆分。'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '为什么要「双格式兼容」',
            icon: Icons.join_full_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _bullet(context, '只写 trailer：鸿蒙相册能认，Google 相册会当成普通照片。'),
                _bullet(context, '只写 XMP：Google 生态能认，鸿蒙相册不一定识别。'),
                _bullet(context, '两者都写：两个生态都能识别，代价是元数据多占约 1KB。'
                    '这也是本工具默认推荐的原因。'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '关于「保存到相册」',
            icon: Icons.photo_library_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _bullet(context, '鸿蒙提供了把封面图 + 视频交给系统、'
                    '由系统自己组装成动态照片资产的接口'
                    '（PhotoSubtype.MOVING_PHOTO）。'),
                _bullet(context, '该接口在部分系统版本上需要相册写入权限，'
                    '或需要通过系统「保存」安全控件触发。'),
                _bullet(context, '所以最稳妥的用法是：用本工具导出单文件，'
                    '再把它保存到手机相册目录，或直接分享出去。'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '已知边界',
            icon: Icons.warning_amber_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _bullet(context, '封面图必须是 JPEG。HEIC / PNG 需要先转成 JPG。'),
                _bullet(context, '视频必须是 MP4 / MOV（ISO-BMFF，含 ftyp 特征码）。'),
                _bullet(context, '本工具不重新编码，图片和视频都是原样搬运，'
                    '所以画质与体积不会有任何损失。'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _paragraph(BuildContext context, String text) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Text(text, style: const TextStyle(fontSize: 13.5, height: 1.7)),
      );

  Widget _code(ColorScheme scheme, String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(14),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            text,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 11.5,
              height: 1.45,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );

  Widget _bullet(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Expanded(
              child: Text(text, style: const TextStyle(fontSize: 13, height: 1.6)),
            ),
          ],
        ),
      );
}
