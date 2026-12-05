import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../imaging/imaging.dart';
import '../widgets/common.dart';
import '../widgets/image_tool_scaffold.dart';

/// 尺寸与裁剪：缩放、比例裁剪、旋转、翻转，一次导出。
class ResizePage extends StatefulWidget {
  const ResizePage({super.key});

  @override
  State<ResizePage> createState() => _ResizePageState();
}

class _ResizePageState extends ImageToolState<ResizePage> {
  static const List<int> _rotateOptions = <int>[0, 90, 180, 270];
  static const List<int> _quickSides = <int>[720, 1080, 1920, 2560];

  final TextEditingController _valueController =
      TextEditingController(text: '1920');
  final TextEditingController _widthController =
      TextEditingController(text: '1080');
  final TextEditingController _heightController =
      TextEditingController(text: '1080');

  ResizeMode _resizeMode = ResizeMode.longestSide;
  double _percent = 50;
  bool _allowUpscale = false;
  CropMode _cropMode = CropMode.none;
  int _rotate = 0;
  bool _flipH = false;
  bool _flipV = false;
  OutputFormat _format = OutputFormat.jpeg;
  int _quality = 92;

  @override
  void onSourceChanged() {
    final OutputFormat? own = bytes == null ? null : ImageCodec.sniffOutputFormat(bytes!);
    if (own != null) _format = own;
  }

  @override
  void dispose() {
    _valueController.dispose();
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  TransformSpec get _spec => TransformSpec(
        resizeMode: _resizeMode,
        resizeValue: int.tryParse(_valueController.text) ?? 1920,
        percent: _percent,
        exactWidth: int.tryParse(_widthController.text) ?? 1080,
        exactHeight: int.tryParse(_heightController.text) ?? 1080,
        allowUpscale: _allowUpscale,
        rotateDegrees: _rotate,
        flipHorizontal: _flipH,
        flipVertical: _flipV,
        cropMode: _cropMode,
        format: _format,
        quality: _quality,
      );

  @override
  Future<ImagingResult> runTool(Uint8List bytes, String baseName) async =>
      ImageOps.transform(bytes, _spec, baseName: baseName);

  /// 按真实处理顺序推演一遍尺寸，让用户在下手前就看到结果。
  ({int width, int height})? _previewSize() {
    final ImageMeta? info = meta;
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    int w = info.width;
    int h = info.height;

    if (_rotate == 90 || _rotate == 270) {
      final int t = w;
      w = h;
      h = t;
    }
    final ({int x, int y, int width, int height}) rect = ImageOps.cropRect(w, h, _spec);
    w = rect.width;
    h = rect.height;

    if (_resizeMode == ResizeMode.none) return (width: w, height: h);
    final ({int width, int height}) target = ImageOps.targetSize(w, h, _spec);
    if (!_allowUpscale &&
        _resizeMode != ResizeMode.exact &&
        (target.width > w || target.height > h)) {
      return (width: w, height: h);
    }
    return target;
  }

  @override
  Widget build(BuildContext context) {
    final ImageMeta? info = meta;
    final ({int width, int height})? preview = _previewSize();
    final bool showValueField = _resizeMode == ResizeMode.longestSide ||
        _resizeMode == ResizeMode.width ||
        _resizeMode == ResizeMode.height;

    return buildToolPage(
      title: '尺寸与裁剪',
      description: '缩放、按比例居中裁剪、旋转与翻转可以一次做完。'
          '默认不放大，避免把照片糊成大图。',
      icon: Icons.crop_rotate_rounded,
      actionLabel: '应用变换',
      panels: <Widget>[
        if (preview != null && info != null)
          _SizePreview(
            from: '${info.width} × ${info.height}',
            to: '${preview.width} × ${preview.height}',
            changed: preview.width != info.width || preview.height != info.height,
          ),
        SectionCard(
          title: '缩放',
          icon: Icons.photo_size_select_large_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: ResizeMode.values.map((ResizeMode m) {
                  return ChoiceChip(
                    label: Text(m.label),
                    selected: _resizeMode == m,
                    onSelected: busy ? null : (_) => setState(() => _resizeMode = m),
                  );
                }).toList(),
              ),
              if (showValueField) ...<Widget>[
                const SizedBox(height: 14),
                TextField(
                  controller: _valueController,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: switch (_resizeMode) {
                      ResizeMode.longestSide => '长边像素',
                      ResizeMode.width => '宽度像素',
                      _ => '高度像素',
                    },
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: _quickSides.map((int v) {
                    return ActionChip(
                      label: Text('$v'),
                      onPressed: busy
                          ? null
                          : () => setState(() => _valueController.text = '$v'),
                    );
                  }).toList(),
                ),
              ],
              if (_resizeMode == ResizeMode.percent) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Slider(
                        value: _percent,
                        min: 10,
                        max: 200,
                        divisions: 38,
                        label: '${_percent.round()}%',
                        onChanged: busy
                            ? null
                            : (double v) => setState(() => _percent = v),
                      ),
                    ),
                    SizedBox(
                      width: 56,
                      child: Text(
                        '${_percent.round()}%',
                        textAlign: TextAlign.right,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
              ],
              if (_resizeMode == ResizeMode.exact) ...<Widget>[
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _widthController,
                        enabled: !busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: '宽',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _heightController,
                        enabled: !busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: '高',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '指定宽高会拉伸画面，长宽比可能与原图不同',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _allowUpscale,
                onChanged:
                    busy ? null : (bool v) => setState(() => _allowUpscale = v),
                title: const Text('允许放大'),
                subtitle: const Text('目标尺寸大于原图时才需要'),
              ),
            ],
          ),
        ),
        SectionCard(
          title: '裁剪',
          subtitle: '按比例居中裁剪，不需要手动拖选框',
          icon: Icons.crop_rounded,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: CropMode.values
                .where((CropMode m) => m != CropMode.custom)
                .map((CropMode m) {
              return ChoiceChip(
                label: Text(m.label),
                selected: _cropMode == m,
                onSelected: busy ? null : (_) => setState(() => _cropMode = m),
              );
            }).toList(),
          ),
        ),
        SectionCard(
          title: '旋转与翻转',
          icon: Icons.rotate_right_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SegmentedButton<int>(
                segments: _rotateOptions
                    .map((int v) => ButtonSegment<int>(
                          value: v,
                          label: Text(v == 0 ? '不旋转' : '$v°'),
                        ))
                    .toList(),
                selected: <int>{_rotate},
                showSelectedIcon: false,
                onSelectionChanged: busy
                    ? null
                    : (Set<int> s) => setState(() => _rotate = s.first),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  FilterChip(
                    label: const Text('水平翻转'),
                    selected: _flipH,
                    onSelected:
                        busy ? null : (bool v) => setState(() => _flipH = v),
                  ),
                  FilterChip(
                    label: const Text('垂直翻转'),
                    selected: _flipV,
                    onSelected:
                        busy ? null : (bool v) => setState(() => _flipV = v),
                  ),
                ],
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
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    const Text('质量'),
                    Expanded(
                      child: Slider(
                        value: _quality.toDouble(),
                        min: 10,
                        max: 100,
                        divisions: 18,
                        label: '$_quality',
                        onChanged: busy
                            ? null
                            : (double v) => setState(() => _quality = v.round()),
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      child: Text('$_quality', textAlign: TextAlign.right),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 「4000 × 3000 → 1920 × 1440」预览条。
class _SizePreview extends StatelessWidget {
  const _SizePreview({
    required this.from,
    required this.to,
    required this.changed,
  });

  final String from;
  final String to;
  final bool changed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.aspect_ratio_rounded,
              size: 18, color: scheme.onSecondaryContainer),
          const SizedBox(width: 10),
          Text(from, style: TextStyle(color: scheme.onSecondaryContainer)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(Icons.arrow_forward_rounded,
                size: 16, color: scheme.onSecondaryContainer),
          ),
          Text(
            to,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: scheme.onSecondaryContainer,
            ),
          ),
          const Spacer(),
          if (!changed)
            Text(
              '无变化',
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onSecondaryContainer.withValues(alpha: 0.7),
              ),
            ),
        ],
      ),
    );
  }
}
