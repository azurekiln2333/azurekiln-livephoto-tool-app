import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/byte_utils.dart';
import '../../core/models.dart';
import '../../imaging/imaging.dart';
import '../widgets/common.dart';
import '../widgets/image_tool_scaffold.dart';

/// EXIF 查看与清理：先看清照片里藏了什么，再决定抹掉什么。
///
/// 清理是**字节级**的：直接在 JPEG 段结构上把元数据段摘掉，不重新编码，
/// 所以画质与文件结构零损失 —— 这和「转成 JPEG 再压一次」是两回事。
class ExifPage extends StatefulWidget {
  const ExifPage({super.key});

  @override
  State<ExifPage> createState() => _ExifPageState();
}

class _ExifPageState extends ImageToolState<ExifPage> {
  bool _keepOrientation = true;

  @override
  Future<ImagingResult> runTool(Uint8List bytes, String baseName) async =>
      ExifTool.clean(
        bytes,
        ExifCleanSpec(keepOrientation: _keepOrientation),
        baseName: baseName,
      );

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final ImageMeta? info = meta;
    final ExifSummary? exif = info?.exif;

    return buildToolPage(
      title: 'EXIF 查看与清理',
      description: '照片里除了画面，还写着拍摄时间、设备型号、机身序列号，'
          '甚至精确到米的 GPS 坐标。分享之前先看一眼。',
      icon: Icons.privacy_tip_rounded,
      actionLabel: '清理元数据',
      panels: <Widget>[
        if (info != null)
          SectionCard(
            title: '文件信息',
            icon: Icons.info_outline_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: ImageMetaReader.rows(info)
                  .map((MetaRow r) => InfoRow(label: r.label, value: r.value))
                  .toList(),
            ),
          ),
        if (exif == null)
          SectionCard(
            title: '元数据',
            icon: Icons.check_circle_outline_rounded,
            child: Text(
              '这张图没有可解析的 EXIF 段，没什么可清理的。',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          )
        else ...<Widget>[
          SectionCard(
            title: '隐私字段',
            subtitle: '下面这些信息会跟着文件一起被分享出去',
            icon: Icons.warning_amber_rounded,
            child: exif.privacyFields.isEmpty
                ? Text(
                    '没有发现明显的隐私字段。',
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  )
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: exif.privacyFields.map((String f) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(Icons.visibility_off_rounded,
                                size: 14, color: scheme.onErrorContainer),
                            const SizedBox(width: 5),
                            Text(
                              f,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.onErrorContainer,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
          SectionCard(
            title: '清理选项',
            icon: Icons.cleaning_services_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _keepOrientation,
                  onChanged: busy
                      ? null
                      : (bool v) => setState(() => _keepOrientation = v),
                  title: const Text('保留方向标记'),
                  subtitle: const Text(
                      '只留一个「照片该不该转 90°」的标签，不含任何隐私内容'),
                ),
                const Divider(height: 24),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(Icons.bolt_rounded, size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '清理是字节级操作：直接把 EXIF / XMP 段从 JPEG 里摘掉，'
                        '不重新编码，所以画质与压缩后的体积都不会变化。',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                if (info != null && info.exifBytes > 0) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    '当前 EXIF 段占用 ${ByteUtils.humanSize(info.exifBytes)}',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (result != null)
          SectionCard(
            title: '清理后',
            subtitle: '只剩文件本身的信息',
            icon: Icons.verified_user_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: ImageMetaReader.rows(ImageMetaReader.read(result!.bytes))
                  .map((MetaRow r) => InfoRow(label: r.label, value: r.value))
                  .toList(),
            ),
          ),
      ],
    );
  }
}
