import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/byte_utils.dart';
import '../../core/live_photo_engine.dart';
import '../../core/models.dart';
import '../../platform/media_gateway.dart';
import '../../state/app_state.dart';
import '../widgets/common.dart';
import 'format_guide_page.dart';

/// 拆分页：把单个动态照片文件拆回图片 + 视频。
class SplitPage extends StatefulWidget {
  const SplitPage({super.key});

  @override
  State<SplitPage> createState() => _SplitPageState();
}

class _SplitItem {
  _SplitItem({required this.file, required this.bytes, required this.info});

  final MediaFile file;
  final Uint8List bytes;
  final LivePhotoInfo info;
}

class _SplitPageState extends State<SplitPage> {
  final List<_SplitItem> _items = <_SplitItem>[];
  final List<(SplitResult, String?)> _results = <(SplitResult, String?)>[];

  bool _trimToEoi = false;
  bool _stripXmp = false;
  bool _busy = false;
  double _progress = 0;
  String _stage = '';
  String? _error;

  Future<void> _pick() async {
    final AppState state = AppScope.of(context);
    final List<MediaFile> files =
        await state.picker.pickLivePhotos(context, maxCount: 20);
    if (files.isEmpty || !mounted) return;

    setState(() {
      _busy = true;
      _stage = '正在解析文件…';
      _error = null;
      _results.clear();
    });

    final List<_SplitItem> loaded = <_SplitItem>[];
    final List<String> failed = <String>[];
    for (final MediaFile file in files) {
      final Uint8List? bytes = await state.gateway.read(file.path);
      if (bytes == null) {
        failed.add('${file.name}：读取失败');
        continue;
      }
      loaded.add(_SplitItem(
        file: file,
        bytes: bytes,
        info: LivePhotoEngine.inspect(bytes),
      ));
    }

    if (!mounted) return;
    setState(() {
      _items
        ..clear()
        ..addAll(loaded);
      _busy = false;
      _stage = '';
      if (failed.isNotEmpty) _error = failed.join('\n');
    });
  }

  Future<void> _run() async {
    final AppState state = AppScope.of(context);
    final List<_SplitItem> todo = _items
        .where((_SplitItem i) => i.info.isLivePhoto)
        .toList();
    if (todo.isEmpty) {
      setState(() => _error = '列表里没有可拆分的动态照片文件');
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _stage = '拆分中…';
      _error = null;
      _results.clear();
    });

    final List<(SplitResult, String?)> results = <(SplitResult, String?)>[];
    final List<String> failed = <String>[];
    final String outputDir = await state.effectiveOutputDirectory();

    for (int i = 0; i < todo.length; i++) {
      final _SplitItem item = todo[i];
      if (!mounted) return;
      setState(() {
        _progress = (i + 1) / todo.length;
        _stage = '${i + 1}/${todo.length}  ${item.file.name}';
      });
      try {
        final SplitResult result = LivePhotoEngine.split(
          item.bytes,
          baseName: item.file.baseName,
          options: SplitOptions(
            trimImageToEoi: _trimToEoi,
            stripXmp: _stripXmp,
          ),
        );

        if (state.gateway.isNative) {
          results.add((result, null));
        } else {
          final String? imagePath = await state.gateway.writeToDirectory(
            dir: outputDir,
            name: result.imageName,
            bytes: result.imageBytes,
          );
          final String? videoPath = await state.gateway.writeToDirectory(
            dir: outputDir,
            name: result.videoName,
            bytes: result.videoBytes,
          );
          results.add((result, imagePath == null ? null : outputDir));
          if (imagePath == null || videoPath == null) {
            failed.add('${item.file.name}：写入失败');
          }
        }
      } on LivePhotoException catch (e) {
        failed.add('${item.file.name}：${e.message}');
      } catch (e) {
        failed.add('${item.file.name}：$e');
      }
    }

    if (!mounted) return;
    setState(() {
      _busy = false;
      _progress = 1;
      _stage = '';
      _results
        ..clear()
        ..addAll(results);
      _error = failed.isEmpty ? null : failed.join('\n');
    });
  }

  Future<void> _savePart(SplitResult result, {required bool video}) async {
    final AppState state = AppScope.of(context);
    final String name = video ? result.videoName : result.imageName;
    final Uint8List bytes = video ? result.videoBytes : result.imageBytes;
    final String? saved = await state.gateway.saveAs(name: name, bytes: bytes);
    if (!mounted) return;
    if (saved == null) {
      final String dir = await state.effectiveOutputDirectory();
      final String? path = await state.gateway
          .writeToDirectory(dir: dir, name: name, bytes: bytes);
      if (!mounted) return;
      _toast(path == null ? '保存失败' : '已写入 $path');
      return;
    }
    _toast('已保存：$saved');
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int splittable =
        _items.where((_SplitItem i) => i.info.isLivePhoto).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('拆分动态照片'),
        actions: <Widget>[
          IconButton(
            tooltip: '格式说明',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const FormatGuidePage()),
            ),
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: <Widget>[
          SectionCard(
            title: '选择文件',
            subtitle: '支持鸿蒙原生容器与 Google Motion Photo 单文件',
            icon: Icons.file_open_outlined,
            trailing: TextButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('选择'),
            ),
            child: _items.isEmpty
                ? EmptyHint(
                    icon: Icons.collections_outlined,
                    title: '还没有选择文件',
                    description: state.gateway.isNative
                        ? '可以一次选择多个 .jpg 动态照片'
                        : '可以一次选择多个 .jpg，拆分结果会写入输出目录',
                  )
                : Column(
                    children: _items
                        .map((_SplitItem item) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _itemTile(item, scheme),
                            ))
                        .toList(),
                  ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '拆分选项',
            icon: Icons.tune_rounded,
            child: Column(
              children: <Widget>[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _trimToEoi,
                  onChanged: _busy ? null : (bool v) => setState(() => _trimToEoi = v),
                  title: const Text('裁剪到 EOI'),
                  subtitle: const Text(
                    '丢弃 EOI 之后的填充与 ctrace 元数据，得到更干净的静态图',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _stripXmp,
                  onChanged: _busy ? null : (bool v) => setState(() => _stripXmp = v),
                  title: const Text('移除 XMP 段'),
                  subtitle: const Text(
                    '去掉动态照片元数据段，图片可作为普通静态照片使用',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (_error != null) ...<Widget>[
            ResultBanner(
              success: false,
              title: '部分文件处理失败',
              details: _error!.split('\n'),
            ),
            const SizedBox(height: 12),
          ],

          if (_results.isNotEmpty) _resultsSection(state, scheme),
        ],
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          border: Border(top: BorderSide(color: scheme.outlineVariant, width: 1)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_busy) ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(_stage,
                          style: const TextStyle(fontSize: 12.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    Text('${(_progress * 100).clamp(0, 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 12.5)),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _progress == 0 ? null : _progress),
                const SizedBox(height: 12),
              ],
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: (_busy || splittable == 0) ? null : _run,
                  icon: const Icon(Icons.call_split_rounded),
                  label: Text(splittable == 0
                      ? '请先选择动态照片'
                      : '拆分 $splittable 个文件'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _itemTile(_SplitItem item, ColorScheme scheme) {
    final bool ok = item.info.isLivePhoto;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(ok ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                  size: 18,
                  color: ok ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
              ),
              ContainerChip(kind: item.info.kind, compact: true),
            ],
          ),
          const SizedBox(height: 8),
          if (ok)
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: <Widget>[
                _kv('图片', ByteUtils.humanSize(item.info.imageSize), scheme),
                _kv('视频', ByteUtils.humanSize(item.info.videoSize), scheme),
                if (item.info.captureId != null && item.info.captureId!.isNotEmpty)
                  _kv('标识', item.info.captureId!, scheme),
              ],
            )
          else
            Text(
              '未检测到动态照片元数据，可能只是普通静态照片',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _kv(String label, String value, ColorScheme scheme) => Text.rich(
        TextSpan(children: <InlineSpan>[
          TextSpan(
              text: '$label ',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          TextSpan(
              text: value,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _resultsSection(AppState state, ColorScheme scheme) => SectionCard(
        title: '拆分结果',
        subtitle: state.gateway.isNative
            ? '点击按钮逐个保存到手机'
            : '已写入输出目录，可再次另存',
        icon: Icons.inventory_2_outlined,
        child: Column(
          children: _results.map(((SplitResult, String?) entry) {
            final SplitResult r = entry.$1;
            final String? dir = entry.$2;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(r.baseName,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    '${r.imageName}  ${ByteUtils.humanSize(r.imageBytes.length)}'
                    '   ·   ${r.videoName}  ${ByteUtils.humanSize(r.videoBytes.length)}',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                  if (dir != null)
                    Text('输出目录：$dir',
                        style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  if (r.notes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(r.notes.join('；'),
                          style: TextStyle(
                              fontSize: 11.5, color: scheme.onSurfaceVariant)),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: () => _savePart(r, video: false),
                        icon: const Icon(Icons.image_outlined, size: 16),
                        label: const Text('保存图片'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => _savePart(r, video: true),
                        icon: const Icon(Icons.movie_outlined, size: 16),
                        label: const Text('保存视频'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      );
}
