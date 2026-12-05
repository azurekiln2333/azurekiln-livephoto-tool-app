import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../imaging/imaging.dart';
import '../widgets/common.dart';
import '../widgets/image_tool_scaffold.dart';

/// 压缩与格式转换：JPEG / PNG / WebP / BMP / TIFF 互转，可调质量、可顺手清 EXIF。
class ConvertPage extends StatefulWidget {
  const ConvertPage({super.key});

  @override
  State<ConvertPage> createState() => _ConvertPageState();
}

class _ConvertPageState extends ImageToolState<ConvertPage> {
  static const List<OutputFormat> _formats = <OutputFormat>[
    OutputFormat.jpeg,
    OutputFormat.png,
    OutputFormat.webp,
    OutputFormat.bmp,
    OutputFormat.tiff,
  ];

  static const List<({String label, int quality})> _presets =
      <({String label, int quality})>[
    (label: '原图画质', quality: 95),
    (label: '推荐', quality: 85),
    (label: '省流量', quality: 65),
  ];

  OutputFormat _format = OutputFormat.jpeg;
  int _quality = 85;
  bool _stripExif = false;

  @override
  void onSourceChanged() {
    // 换图时把格式切回这张图原来的格式，符合「我只是想压一下」的直觉
    final OutputFormat? own = bytes == null ? null : ImageCodec.sniffOutputFormat(bytes!);
    if (own != null) _format = own;
  }

  @override
  Future<ImagingResult> runTool(Uint8List bytes, String baseName) async =>
      ImageOps.convert(
        bytes,
        ConvertSpec(format: _format, quality: _quality, stripExif: _stripExif),
        baseName: baseName,
      );

  @override
  Widget build(BuildContext context) {
    return buildToolPage(
      title: '压缩与格式转换',
      description: '换一种编码方式或压低质量来减小体积。默认只动编码、不改像素，'
          '所以画面构图与尺寸完全不变。',
      icon: Icons.compress_rounded,
      actionLabel: '开始转换',
      panels: <Widget>[
        SectionCard(
          title: '目标格式',
          subtitle: 'PNG 无损但体积大；WebP 兼顾体积与画质',
          icon: Icons.swap_horiz_rounded,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _formats.map((OutputFormat f) {
              return ChoiceChip(
                label: Text(f.label),
                selected: _format == f,
                onSelected: busy ? null : (_) => setState(() => _format = f),
              );
            }).toList(),
          ),
        ),
        if (_format.hasQuality)
          SectionCard(
            title: '质量',
            subtitle: '数值越低体积越小，${_format.label} 是有损格式',
            icon: Icons.tune_rounded,
            trailing: Text(
              '$_quality',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Slider(
                  value: _quality.toDouble(),
                  min: 10,
                  max: 100,
                  divisions: 18,
                  label: '$_quality',
                  onChanged:
                      busy ? null : (double v) => setState(() => _quality = v.round()),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: _presets.map((({String label, int quality}) p) {
                    return ActionChip(
                      label: Text('${p.label} ${p.quality}'),
                      onPressed:
                          busy ? null : () => setState(() => _quality = p.quality),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        SectionCard(
          title: '元数据',
          icon: Icons.privacy_tip_outlined,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _stripExif,
            onChanged:
                busy ? null : (bool v) => setState(() => _stripExif = v),
            title: const Text('顺带清除 EXIF 与 XMP'),
            subtitle: const Text('拿去分享的照片建议打开，抹掉定位与设备信息'),
          ),
        ),
      ],
    );
  }
}
