import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/byte_utils.dart';
import '../../imaging/imaging.dart';
import '../../platform/media_gateway.dart';
import '../../state/app_state.dart';
import 'common.dart';

/// 图片工具页的公共流程：选图 → 预览 → 调参 → 执行 → 保存。
///
/// 压缩、尺寸、EXIF、水印四个工具的交互骨架完全一致，只有中间那块参数面板
/// 不同，所以把状态机与页面结构放在这个基类里，子类只要实现 [runTool]，
/// 并在 `build` 里调用 [buildToolPage] 把自己的参数面板传进去。
abstract class ImageToolState<W extends StatefulWidget> extends State<W> {
  Uint8List? bytes;
  MediaFile? file;
  ImageMeta? meta;

  bool busy = false;
  String stage = '';
  ImagingResult? result;
  String? error;
  String savedPath = '';

  /// 输出文件名用的基名（去掉扩展名）。
  String get baseName {
    final String name = file?.name ?? '';
    if (name.isEmpty) return 'image';
    final int dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /// 真正执行处理。由子类按自己的参数实现。
  Future<ImagingResult> runTool(Uint8List bytes, String baseName);

  // ---------------------------------------------------------------------
  // 流程
  // ---------------------------------------------------------------------

  /// 选一张图片。鸿蒙走系统相册，桌面端走内置文件浏览器。
  @protected
  Future<void> pickSource() async {
    final AppState state = AppScope.of(context);
    final List<MediaFile> picked = await state.picker.pickImages(context);
    if (!mounted || picked.isEmpty) return;

    final MediaFile chosen = picked.first;
    setState(() {
      busy = true;
      stage = '正在读取图片…';
      error = null;
    });

    Uint8List? data;
    try {
      data = await state.gateway.read(chosen.path);
    } catch (e) {
      _fail('读取失败：$e');
      return;
    }
    if (!mounted) return;
    if (data == null || data.isEmpty) {
      _fail('读取失败：${chosen.name}');
      return;
    }

    final Uint8List loaded = data;
    ImageMeta? info;
    try {
      info = ImageMetaReader.read(loaded);
    } on ImagingException catch (e) {
      _fail(e.hint == null ? e.message : '${e.message}\n${e.hint}');
      return;
    }
    if (!mounted) return;

    setState(() {
      busy = false;
      stage = '';
      file = chosen;
      bytes = loaded;
      meta = info;
      result = null;
      savedPath = '';
      error = null;
    });
    onSourceChanged();
  }

  /// 子类可以在这里把参数面板重置成适合新图片的默认值。
  @protected
  void onSourceChanged() {}

  @protected
  void clearSource() {
    setState(() {
      bytes = null;
      file = null;
      meta = null;
      result = null;
      savedPath = '';
      error = null;
    });
    onSourceChanged();
  }

  @protected
  Future<void> run() async {
    final Uint8List? source = bytes;
    if (source == null || busy) return;
    setState(() {
      busy = true;
      stage = '正在处理…';
      error = null;
      result = null;
      savedPath = '';
    });
    try {
      final ImagingResult out = await runTool(source, baseName);
      if (!mounted) return;
      setState(() {
        busy = false;
        stage = '';
        result = out;
      });
    } on ImagingException catch (e) {
      _fail(e.hint == null ? e.message : '${e.message}\n${e.hint}');
    } catch (e) {
      _fail('处理失败：$e');
    }
  }

  @protected
  Future<void> saveResult() async {
    final ImagingResult? out = result;
    if (out == null || busy) return;
    final AppState state = AppScope.of(context);

    setState(() {
      busy = true;
      stage = '正在保存…';
      error = null;
    });
    try {
      // 鸿蒙会弹出系统「另存为」；桌面端没有系统对话框，写进设置里的输出目录
      String? path =
          await state.gateway.saveAs(name: out.outputName, bytes: out.bytes);
      path ??= await state.gateway.writeToDirectory(
        dir: await state.effectiveOutputDirectory(),
        name: out.outputName,
        bytes: out.bytes,
      );
      if (!mounted) return;
      setState(() {
        busy = false;
        stage = '';
        savedPath = path ?? '';
        if (path == null) error = '保存失败：目标目录不可写';
      });
      if (path != null) toast('已保存到 $path');
    } catch (e) {
      _fail('保存失败：$e');
    }
  }

  @protected
  void toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      busy = false;
      stage = '';
      error = message;
    });
  }

  // ---------------------------------------------------------------------
  // 页面结构
  // ---------------------------------------------------------------------

  /// 统一的页面骨架。子类在 `build` 里调用它，只传自己的参数面板。
  @protected
  Widget buildToolPage({
    required String title,
    required String description,
    required IconData icon,
    required String actionLabel,
    required List<Widget> panels,
    List<Widget> extraActions = const <Widget>[],
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final ImageMeta? info = meta;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: <Widget>[
          ...extraActions,
          if (bytes != null)
            IconButton(
              tooltip: '换一张图片',
              onPressed: busy ? null : clearSource,
              icon: const Icon(Icons.swap_horiz_rounded),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: <Widget>[
          _IntroCard(icon: icon, title: title, description: description),
          const SizedBox(height: 12),
          if (bytes == null)
            EmptyHint(
              icon: Icons.add_photo_alternate_outlined,
              title: '还没有选择图片',
              description: '支持 JPEG / PNG / WebP / GIF / BMP / TIFF',
              action: FilledButton.icon(
                onPressed: busy ? null : pickSource,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('选择图片'),
              ),
            )
          else ...<Widget>[
            _SourceCard(
              file: file!,
              bytes: bytes!,
              meta: info,
              onReplace: busy ? null : pickSource,
              onRemove: busy ? null : clearSource,
            ),
            const SizedBox(height: 12),
            ...panels,
            if (result != null) ...<Widget>[
              const SizedBox(height: 12),
              _ResultCard(
                result: result!,
                savedPath: savedPath,
                onSave: busy ? null : saveResult,
              ),
            ],
          ],
          if (error != null) ...<Widget>[
            const SizedBox(height: 12),
            ResultBanner(
              success: false,
              title: '出错了',
              details: error!.split('\n'),
            ),
          ],
          if (busy && stage.isNotEmpty) ...<Widget>[
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stage,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: FilledButton.icon(
          onPressed: bytes == null || busy ? null : run,
          icon: Icon(result == null ? Icons.play_arrow_rounded : Icons.refresh_rounded),
          label: Text(
            bytes == null
                ? '请先选择图片'
                : (result == null ? actionLabel : '$actionLabel（重新处理）'),
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
      ),
    );
  }
}

/// 顶部说明卡。
class _IntroCard extends StatelessWidget {
  const _IntroCard({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, color: scheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              description,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 已选图片：缩略图 + 基本信息。
class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.file,
    required this.bytes,
    required this.meta,
    this.onReplace,
    this.onRemove,
  });

  final MediaFile file;
  final Uint8List bytes;
  final ImageMeta? meta;
  final VoidCallback? onReplace;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final ImageMeta? info = meta;
    final String detail = info == null
        ? ByteUtils.humanSize(file.size)
        : '${info.formatLabel} · ${info.width}×${info.height} · '
            '${ByteUtils.humanSize(info.size)}';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 84,
                height: 84,
                child: Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  cacheWidth: 320,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    file.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: <Widget>[
                      if (onReplace != null)
                        TextButton.icon(
                          onPressed: onReplace,
                          icon: const Icon(Icons.photo_library_outlined, size: 16),
                          label: const Text('换一张'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 32),
                          ),
                        ),
                      if (onRemove != null)
                        TextButton.icon(
                          onPressed: onRemove,
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: const Text('移除'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 32),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 处理结果：体积对比 + 变更说明 + 保存。
class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.result,
    required this.savedPath,
    this.onSave,
  });

  final ImagingResult result;
  final String savedPath;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final double ratio = result.sizeRatio;
    final String change = ratio <= 1
        ? '缩小 ${((1 - ratio) * 100).toStringAsFixed(1)}%'
        : '增大 ${((ratio - 1) * 100).toStringAsFixed(1)}%';

    return Card(
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.check_circle_rounded, color: scheme.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    result.outputName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                _Metric(
                  label: '处理前',
                  value: ByteUtils.humanSize(result.inputSize),
                ),
                Icon(Icons.arrow_forward_rounded,
                    size: 16, color: scheme.onSurfaceVariant),
                _Metric(
                  label: '处理后',
                  value: ByteUtils.humanSize(result.size),
                  highlight: true,
                ),
                const Spacer(),
                _Metric(label: '体积', value: change),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${result.width} × ${result.height} · ${result.format.label}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            if (result.notes.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              ...result.notes.map(
                (String n) => Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('· ',
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                      Expanded(
                        child: Text(
                          n,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                FilledButton.icon(
                  onPressed: onSave,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(savedPath.isEmpty ? '保存结果' : '再存一份'),
                ),
                if (savedPath.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      savedPath,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: highlight ? scheme.primary : null,
            ),
          ),
        ],
      ),
    );
  }
}
