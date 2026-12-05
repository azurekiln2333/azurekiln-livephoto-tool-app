import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../platform/media_gateway.dart';
import '../../state/app_state.dart';
import '../../imaging/imaging.dart';
import '../widgets/common.dart';
import '../widgets/image_tool_scaffold.dart';

/// 加水印：文字或图片，五个定位点，可平铺。
class WatermarkPage extends StatefulWidget {
  const WatermarkPage({super.key});

  @override
  State<WatermarkPage> createState() => _WatermarkPageState();
}

class _WatermarkPageState extends ImageToolState<WatermarkPage> {
  static const List<({String label, int value})> _colors =
      <({String label, int value})>[
    (label: '白', value: 0xFFFFFFFF),
    (label: '黑', value: 0xFF000000),
    (label: '红', value: 0xFFE53935),
    (label: '金', value: 0xFFFFC107),
  ];

  final TextEditingController _textController =
      TextEditingController(text: '© 2026');

  WatermarkKind _kind = WatermarkKind.text;
  Uint8List? _markBytes;
  String _markName = '';
  int _colorValue = 0xFFFFFFFF;
  WatermarkPosition _position = WatermarkPosition.bottomRight;
  double _scale = 0.055;
  double _opacity = 0.8;
  double _margin = 0.035;
  bool _tile = false;
  OutputFormat _format = OutputFormat.jpeg;
  int _quality = 92;

  @override
  void onSourceChanged() {
    final OutputFormat? own = bytes == null ? null : ImageCodec.sniffOutputFormat(bytes!);
    if (own != null) _format = own;
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  WatermarkSpec get _spec => WatermarkSpec(
        kind: _kind,
        text: _textController.text,
        imageBytes: _markBytes,
        position: _position,
        scale: _scale,
        opacity: _opacity,
        margin: _margin,
        colorValue: _colorValue,
        tile: _tile,
        format: _format,
        quality: _quality,
      );

  @override
  Future<ImagingResult> runTool(Uint8List bytes, String baseName) async =>
      Watermarker.apply(bytes, _spec, baseName: baseName);

  /// 选一张图片作为水印素材（PNG 带透明通道效果最好）。
  Future<void> _pickMark() async {
    final AppState state = AppScope.of(context);
    final List<MediaFile> picked = await state.picker.pickImages(context);
    if (!mounted || picked.isEmpty) return;
    final Uint8List? data = await state.gateway.read(picked.first.path);
    if (!mounted || data == null || data.isEmpty) return;
    setState(() {
      _markBytes = data;
      _markName = picked.first.name;
      _kind = WatermarkKind.image;
      _scale = 0.12; // 图片水印的 scale 是「高度占短边比例」，比字号大得多
    });
  }

  void _switchKind(WatermarkKind kind) {
    setState(() {
      _kind = kind;
      _scale = kind == WatermarkKind.text ? 0.055 : 0.12;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return buildToolPage(
      title: '加水印',
      description: '文字水印用系统字体排版，中文不会变成方块；'
          '图片水印建议用带透明通道的 PNG。位置按短边比例摆放，换尺寸也不会跑偏。',
      icon: Icons.branding_watermark_rounded,
      actionLabel: '生成水印图',
      panels: <Widget>[
        SectionCard(
          title: '水印类型',
          icon: Icons.category_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SegmentedButton<WatermarkKind>(
                segments: const <ButtonSegment<WatermarkKind>>[
                  ButtonSegment<WatermarkKind>(
                    value: WatermarkKind.text,
                    label: Text('文字'),
                    icon: Icon(Icons.text_fields_rounded),
                  ),
                  ButtonSegment<WatermarkKind>(
                    value: WatermarkKind.image,
                    label: Text('图片'),
                    icon: Icon(Icons.image_rounded),
                  ),
                ],
                selected: <WatermarkKind>{_kind},
                showSelectedIcon: false,
                onSelectionChanged:
                    busy ? null : (Set<WatermarkKind> s) => _switchKind(s.first),
              ),
              const SizedBox(height: 14),
              if (_kind == WatermarkKind.text) ...<Widget>[
                TextField(
                  controller: _textController,
                  enabled: !busy,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    labelText: '水印文字',
                    border: OutlineInputBorder(),
                    isDense: true,
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  children: _colors.map((({String label, int value}) c) {
                    final bool selected = _colorValue == c.value;
                    return Tooltip(
                      message: c.label,
                      child: InkWell(
                        onTap: busy
                            ? null
                            : () => setState(() => _colorValue = c.value),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Color(c.value),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected
                                  ? scheme.primary
                                  : scheme.outlineVariant,
                              width: selected ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ] else ...<Widget>[
                if (_markBytes != null) ...<Widget>[
                  Row(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: Image.memory(
                            _markBytes!,
                            fit: BoxFit.contain,
                            cacheWidth: 240,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _markName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                OutlinedButton.icon(
                  onPressed: busy ? null : _pickMark,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(_markBytes == null ? '选择水印图片' : '换一张水印图'),
                ),
              ],
            ],
          ),
        ),
        SectionCard(
          title: '位置',
          icon: Icons.place_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: WatermarkPosition.values.map((WatermarkPosition p) {
                  return ChoiceChip(
                    label: Text(p.label),
                    selected: _position == p,
                    onSelected:
                        busy ? null : (_) => setState(() => _position = p),
                  );
                }).toList(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _tile,
                onChanged: busy ? null : (bool v) => setState(() => _tile = v),
                title: const Text('平铺整张图'),
                subtitle: const Text('打开后忽略上面的定位，按网格铺满'),
              ),
            ],
          ),
        ),
        SectionCard(
          title: '外观',
          icon: Icons.opacity_rounded,
          child: Column(
            children: <Widget>[
              _SliderRow(
                label: _kind == WatermarkKind.text ? '字号' : '大小',
                value: _scale,
                min: 0.02,
                max: 0.3,
                display: '${(_scale * 100).toStringAsFixed(1)}% 短边',
                onChanged: busy
                    ? null
                    : (double v) => setState(() => _scale = v),
              ),
              _SliderRow(
                label: '不透明度',
                value: _opacity,
                min: 0.1,
                max: 1,
                display: '${(_opacity * 100).round()}%',
                onChanged: busy
                    ? null
                    : (double v) => setState(() => _opacity = v),
              ),
              _SliderRow(
                label: '边距',
                value: _margin,
                min: 0,
                max: 0.15,
                display: '${(_margin * 100).toStringAsFixed(1)}% 短边',
                onChanged: busy
                    ? null
                    : (double v) => setState(() => _margin = v),
              ),
            ],
          ),
        ),
        SectionCard(
          title: '输出',
          icon: Icons.save_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                children: <OutputFormat>[
                  OutputFormat.jpeg,
                  OutputFormat.png,
                  OutputFormat.webp,
                ].map((OutputFormat f) {
                  return ChoiceChip(
                    label: Text(f.label),
                    selected: _format == f,
                    onSelected: busy ? null : (_) => setState(() => _format = f),
                  );
                }).toList(),
              ),
              if (_format.hasQuality) ...<Widget>[
                _SliderRow(
                  label: '质量',
                  value: _quality.toDouble(),
                  min: 10,
                  max: 100,
                  display: '$_quality',
                  onChanged: busy
                      ? null
                      : (double v) => setState(() => _quality = v.round()),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 62,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 78,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11.5),
          ),
        ),
      ],
    );
  }
}
