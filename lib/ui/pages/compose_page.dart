import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/byte_utils.dart';
import '../../core/live_photo_engine.dart';
import '../../core/models.dart';
import '../../platform/media_gateway.dart';
import '../../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/local_file_picker.dart';
import 'format_guide_page.dart';

/// 合成页：把一张封面图 + 一段视频合成**单个**动态照片文件。
class ComposePage extends StatefulWidget {
  const ComposePage({super.key});

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _captureIdController = TextEditingController();
  bool _captureIdSynced = false;

  MediaFile? _image;
  MediaFile? _video;
  Uint8List? _imageBytes;
  Uint8List? _videoBytes;
  ExifSummary? _exif;
  LivePhotoInfo? _imageInfo;

  /// 源动态照片的名字，用作默认输出文件名。
  String _sourceName = '';

  bool _busy = false;
  double _progress = 0;
  String _stage = '';
  MergeResult? _result;
  String? _error;

  /// 桌面端批量：目录里识别出的动态照片。
  String? _batchSourceDir;
  List<MediaFile> _batchSources = <MediaFile>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_captureIdSynced) {
      _captureIdSynced = true;
      _captureIdController.text = AppScope.of(context).captureId;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _captureIdController.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------
  // 选择源动态照片
  // ------------------------------------------------------------------

  /// 唯一的素材入口：选一张动态照片，图片与视频一起读出来。
  ///
  /// 图片和视频本来就是同一张动态照片的两个部分，所以不提供分开选择——
  /// 否则界面上摆两个「选择」按钮，会让人以为要挑两样东西。
  Future<void> _pickSource() async {
    final AppState state = AppScope.of(context);
    setState(() {
      _busy = true;
      _stage = '正在读取动态照片…';
      _error = null;
      _result = null;
    });

    try {
      if (state.gateway.isNative) {
        await _pickFromGallery(state);
      } else {
        await _pickFromDisk(state);
      }
    } on PlatformException catch (e) {
      _fail('系统相册接口不可用：${e.message ?? e.code}');
    } on LivePhotoException catch (e) {
      _fail(e.hint == null ? e.message : '${e.message}\n${e.hint}');
    } catch (e) {
      _fail('读取失败：$e');
    }
  }

  /// 鸿蒙：相册选择器一次带回图片与视频。
  Future<void> _pickFromGallery(AppState state) async {
    final LivePhotoPick? pick = await state.gateway.pickLivePhoto();
    if (!mounted) return;
    if (pick == null) {
      _settle(); // 用户取消
      return;
    }
    // 先落到非空局部变量：闭包内部无法沿用可空提升
    final LivePhotoPick chosen = pick;

    final Uint8List? imageBytes = await state.gateway.read(chosen.imagePath);
    final Uint8List? videoBytes = await state.gateway.read(chosen.videoPath);
    if (!mounted) return;
    if (imageBytes == null || videoBytes == null) {
      _fail('读取动态照片内容失败');
      return;
    }
    _applySource(
      imageBytes: imageBytes,
      videoBytes: videoBytes,
      image: chosen.image,
      video: chosen.video,
      name: chosen.name.isNotEmpty ? chosen.name : chosen.image.baseName,
    );
  }

  /// 桌面：选一个单文件动态照片，拆出图片与视频后再按目标格式组装。
  Future<void> _pickFromDisk(AppState state) async {
    final List<MediaFile> files =
        await state.picker.pickLivePhotos(context, maxCount: 1);
    if (files.isEmpty || !mounted) {
      _settle(); // 用户取消
      return;
    }
    final MediaFile file = files.first;
    final Uint8List? bytes = await state.gateway.read(file.path);
    if (!mounted) return;
    if (bytes == null) {
      _fail('无法读取文件：${file.path}');
      return;
    }
    // 选到普通静态照片时 split 会抛 LivePhotoException，由 _pickSource 统一兜住
    final SplitResult parts =
        LivePhotoEngine.split(bytes, baseName: file.baseName);
    _applySource(
      imageBytes: parts.imageBytes,
      videoBytes: parts.videoBytes,
      image: MediaFile(
        path: file.path,
        name: parts.imageName,
        size: parts.imageBytes.length,
      ),
      video: MediaFile(
        path: file.path,
        name: parts.videoName,
        size: parts.videoBytes.length,
      ),
      name: file.baseName,
    );
  }

  void _applySource({
    required Uint8List imageBytes,
    required Uint8List videoBytes,
    required MediaFile image,
    required MediaFile video,
    required String name,
  }) {
    final LivePhotoInfo info = LivePhotoEngine.inspect(imageBytes);
    setState(() {
      _image = image;
      _video = video;
      _imageBytes = imageBytes;
      _videoBytes = videoBytes;
      _imageInfo = info;
      _exif = info.exif;
      _sourceName = name;
      _nameController.text = name;
      _busy = false;
      _stage = '';
    });
  }

  /// 用户取消：只收掉进度状态，保留已有素材。
  void _settle() {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _stage = '';
    });
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _stage = '';
      _error = message;
    });
  }

  /// 桌面端批量：扫描目录里所有单文件动态照片。
  Future<void> _scanFolder() async {
    final String? dir = await LocalFilePicker.pickDirectory(
      context,
      title: '选择存放动态照片的文件夹',
      initialDirectory: _batchSourceDir,
    );
    if (dir == null || !mounted) return;

    setState(() {
      _busy = true;
      _stage = '正在扫描动态照片…';
      _error = null;
      _result = null;
    });

    final List<MediaFile> found = <MediaFile>[];
    for (final FileSystemEntity entity in Directory(dir).listSync()) {
      if (entity is! File) continue;
      final String name = entity.uri.pathSegments.last;
      final String lower = name.toLowerCase();
      if (!lower.endsWith('.jpg') && !lower.endsWith('.jpeg')) continue;
      try {
        final Uint8List bytes = await entity.readAsBytes();
        // 只收真正的动态照片，普通静态照片没有视频、无法重新打包
        if (LivePhotoEngine.inspect(bytes).isLivePhoto) {
          found.add(MediaFile(path: entity.path, name: name, size: bytes.length));
        }
      } on FileSystemException {
        // 读不了的文件直接跳过
      }
    }

    if (!mounted) return;
    setState(() {
      _batchSourceDir = dir;
      _batchSources = found;
      _busy = false;
      _stage = '';
    });
  }

  // ------------------------------------------------------------------
  // 合成
  // ------------------------------------------------------------------

  Future<void> _merge({bool exportAfter = true}) async {
    final AppState state = AppScope.of(context);
    if (_imageBytes == null || _videoBytes == null) {
      setState(() => _error = '请先选择一张动态照片');
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0.2;
      _stage = '正在组装容器…';
      _error = null;
      _result = null;
    });

    try {
      final String name = _nameController.text.trim().isEmpty
          ? (_sourceName.isEmpty ? 'livephoto' : _sourceName)
          : _nameController.text.trim();
      final MergeResult result = LivePhotoEngine.merge(
        imageBytes: _imageBytes!,
        videoBytes: _videoBytes!,
        outputBaseName: name,
        options: state.mergeOptions,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _progress = 0.75;
        _stage = '正在写出文件…';
      });

      if (exportAfter) {
        final String? saved = await _export(result, state);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _progress = 1;
          _stage = '';
        });
        _toast(saved == null
            ? '单文件已生成（${ByteUtils.humanSize(result.size)}），但未写出到磁盘'
            : '已导出：$saved');
      } else {
        setState(() {
          _busy = false;
          _progress = 1;
          _stage = '';
        });
      }
    } on LivePhotoException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _stage = '';
        _error = e.hint == null ? e.message : '${e.message}\n${e.hint}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _stage = '';
        _error = '合成失败：$e';
      });
    }
  }

  /// 导出：优先系统「另存为」，否则写入配置的输出目录。
  Future<String?> _export(MergeResult result, AppState state) async {
    final String? saved = await state.gateway
        .saveAs(name: result.outputName, bytes: result.bytes);
    if (saved != null) return saved;
    final String dir = await state.effectiveOutputDirectory();
    return state.gateway.writeToDirectory(
      dir: dir,
      name: result.outputName,
      bytes: result.bytes,
    );
  }

  /// 通过系统相册接口保存为真正的动态照片资产（封面图 + 视频分开传入，由系统组装）。
  Future<void> _saveToAlbum() async {
    final AppState state = AppScope.of(context);
    if (_imageBytes == null || _videoBytes == null) return;

    setState(() {
      _busy = true;
      _stage = '正在调用系统相册接口…';
      _error = null;
    });

    final String? imagePath = await state.gateway.writeTemp(
      name: _image?.name ?? 'cover.jpg',
      bytes: _imageBytes!,
    );
    final String? videoPath = await state.gateway.writeTemp(
      name: _video?.name ?? 'motion.mp4',
      bytes: _videoBytes!,
    );

    String? uri;
    if (imagePath != null && videoPath != null) {
      uri = await state.gateway.saveToAlbum(imagePath: imagePath, videoPath: videoPath);
    }

    if (!mounted) return;
    setState(() {
      _busy = false;
      _stage = '';
      if (uri == null) {
        _error = '系统相册接口不可用或权限不足。\n'
            '请改用「合成并导出单文件」，把生成的 .jpg 直接保存到手机即可被相册识别为动态照片。';
      }
    });
    if (uri != null) _toast('已保存到相册：$uri');
  }

  /// 桌面端批量：把目录里的动态照片逐个重新导出。
  Future<void> _runBatch() async {
    final AppState state = AppScope.of(context);
    if (_batchSources.isEmpty) return;

    setState(() {
      _busy = true;
      _progress = 0;
      _stage = '批量导出中…';
      _error = null;
      _result = null;
    });

    final String outputDir = await state.effectiveOutputDirectory();
    int ok = 0;
    final List<String> failures = <String>[];

    for (int i = 0; i < _batchSources.length; i++) {
      final MediaFile file = _batchSources[i];
      if (!mounted) return;
      setState(() {
        _progress = (i + 1) / _batchSources.length;
        _stage = '${i + 1}/${_batchSources.length}  ${file.name}';
      });
      try {
        final Uint8List bytes = await File(file.path).readAsBytes();
        final SplitResult parts =
            LivePhotoEngine.split(bytes, baseName: file.baseName);
        final MergeResult result = LivePhotoEngine.merge(
          imageBytes: parts.imageBytes,
          videoBytes: parts.videoBytes,
          outputBaseName: file.baseName,
          options: state.mergeOptions,
        );
        final String? path = await state.gateway.writeToDirectory(
          dir: outputDir,
          name: result.outputName,
          bytes: result.bytes,
        );
        if (path == null) {
          failures.add('${file.name}：写入失败');
        } else {
          ok++;
        }
      } on LivePhotoException catch (e) {
        failures.add('${file.name}：${e.message}');
      } catch (e) {
        failures.add('${file.name}：$e');
      }
    }

    if (!mounted) return;
    setState(() {
      _busy = false;
      _progress = 1;
      _stage = '';
      _error = failures.isEmpty ? null : failures.join('\n');
    });
    _toast('批量完成：成功 $ok 个，输出目录 $outputDir');
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ------------------------------------------------------------------
  // 界面
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('导出动态照片'),
        actions: <Widget>[
          IconButton(
            tooltip: '格式说明',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const FormatGuidePage(),
              ),
            ),
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: <Widget>[
          _introCard(scheme),
          const SizedBox(height: 12),

          // ---- 1. 源动态照片 ----
          // 唯一的素材入口：图片和视频本来就是同一张动态照片的两个部分，
          // 分开摆两个「选择」按钮只会让人以为要挑两样东西。
          SectionCard(
            title: '① 动态照片',
            subtitle: state.gateway.isNative
                ? '从相册选一张，图片和视频会一起读出来'
                : '选择一个单文件动态照片（内含视频的 .jpg）',
            icon: Icons.auto_awesome_motion_rounded,
            trailing: _imageBytes == null
                ? null
                : TextButton.icon(
                    onPressed: _busy ? null : _pickSource,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('更换'),
                  ),
            child: _imageBytes == null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      const EmptyHint(
                        icon: Icons.auto_awesome_motion_rounded,
                        title: '还没有选择动态照片',
                        description: '支持鸿蒙单文件动态照片与 Google Motion Photo；'
                            '普通静态照片不含视频，无法导出',
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: _busy ? null : _pickSource,
                        icon: Icon(
                          state.gateway.isNative
                              ? Icons.photo_library_outlined
                              : Icons.folder_open_rounded,
                          size: 18,
                        ),
                        label: Text(
                          state.gateway.isNative ? '选择动态照片' : '选择动态照片文件',
                        ),
                      ),
                    ],
                  )
                : _sourcePreview(scheme),
          ),
          const SizedBox(height: 12),

          // ---- 2. 输出设置 ----
          SectionCard(
            title: '② 输出设置',
            icon: Icons.tune_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('容器格式', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                SegmentedButton<ContainerStrategy>(
                  segments: ContainerStrategy.values
                      .map((ContainerStrategy s) => ButtonSegment<ContainerStrategy>(
                            value: s,
                            label: Text(
                              switch (s) {
                                ContainerStrategy.hybrid => '双兼容',
                                ContainerStrategy.huaweiOnly => '鸿蒙',
                                ContainerStrategy.googleOnly => 'Google',
                              },
                              style: const TextStyle(fontSize: 13),
                            ),
                            icon: Icon(
                              switch (s) {
                                ContainerStrategy.hybrid => Icons.join_full_rounded,
                                ContainerStrategy.huaweiOnly => Icons.phone_android_rounded,
                                ContainerStrategy.googleOnly => Icons.cloud_rounded,
                              },
                              size: 16,
                            ),
                          ))
                      .toList(),
                  selected: <ContainerStrategy>{state.strategy},
                  showSelectedIcon: false,
                  onSelectionChanged: (Set<ContainerStrategy> value) =>
                      state.strategy = value.first,
                ),
                const SizedBox(height: 8),
                Text(
                  state.strategy.description,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: state.reuseSourceExtras,
                  onChanged: (bool v) => state.reuseSourceExtras = v,
                  title: const Text('沿用源图附加数据'),
                  subtitle: const Text(
                    '源图带鸿蒙 ctrace / DfxData 元数据盒时一并保留，更贴近相机原始结构',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  title: const Text('高级选项', style: TextStyle(fontSize: 14)),
                  children: <Widget>[
                    TextField(
                      controller: _captureIdController,
                      decoration: const InputDecoration(
                        labelText: 'trailer 采集标识（可留空）',
                        helperText: '写入单文件尾部 20 字节字段，形如 671:503',
                        helperMaxLines: 2,
                        isDense: true,
                      ),
                      onChanged: (String v) => state.captureId = v,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: '输出文件名',
                    suffixText: '.jpg',
                    isDense: true,
                  ),
                ),
                if (!state.gateway.isNative) ...<Widget>[
                  const SizedBox(height: 12),
                  _outputDirectoryRow(state),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ---- 4. 批量（桌面） ----
          if (!state.gateway.isNative) _batchCard(state),
          if (!state.gateway.isNative) const SizedBox(height: 12),

          if (_error != null) ...<Widget>[
            ResultBanner(
              success: false,
              title: '出错了',
              details: _error!.split('\n'),
            ),
            const SizedBox(height: 12),
          ],

          if (_result != null) _resultCard(state, _result!),
        ],
      ),
      bottomNavigationBar: _bottomBar(state),
    );
  }

  Widget _introCard(ColorScheme scheme) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            colors: <Color>[
              scheme.primaryContainer,
              scheme.tertiaryContainer.withValues(alpha: 0.7),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.auto_awesome_rounded, color: scheme.onPrimaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '把一张动态照片重新打包成一个 .jpg 文件：'
                '图片 + 视频 + 40 字节尾部元数据，鸿蒙相册会把它识别为动态照片。'
                '可在鸿蒙原生容器与 Google Motion Photo 之间互转。',
                style: TextStyle(
                    fontSize: 13, height: 1.5, color: scheme.onPrimaryContainer),
              ),
            ),
          ],
        ),
      );

  /// 已选中的源动态照片：封面帧 + 视频 + 容器信息，全部只读展示。
  ///
  /// 这里刻意不放「选择」按钮——两个部分来自同一次选择，换就整体换。
  Widget _sourcePreview(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        MediaTile(
          file: _image!,
          preview: _imageBytes,
          subtitle: '封面帧 · ${ByteUtils.humanSize(_image!.size)}'
              '${_exif?.imageWidth != null ? ' · ${_exif!.imageWidth}×${_exif!.imageHeight}' : ''}',
        ),
        const SizedBox(height: 8),
        MediaTile(
          file: _video!,
          subtitle: '视频 · ${ByteUtils.humanSize(_video!.size)}',
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            ContainerChip(kind: _imageInfo!.kind),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已解析源容器，将按下方设置重新打包成单个文件',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        if (_exif != null && !_exif!.isEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _exifBlock(_exif!),
        ],
      ],
    );
  }

  Widget _exifBlock(ExifSummary exif) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<Widget> rows = <Widget>[
      if (exif.bestDate != null)
        InfoRow(
          label: '拍摄时间',
          value: _formatDate(exif.bestDate!),
          icon: Icons.schedule_rounded,
        ),
      if (exif.make != null || exif.model != null)
        InfoRow(
          label: '设备',
          value: <String?>[exif.make, exif.model].whereType<String>().join(' '),
          icon: Icons.photo_camera_outlined,
        ),
      if (exif.imageWidth != null && exif.imageHeight != null)
        InfoRow(
          label: '尺寸',
          value: '${exif.imageWidth} × ${exif.imageHeight}',
          icon: Icons.aspect_ratio_rounded,
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
    );
  }

  Widget _outputDirectoryRow(AppState state) => Row(
        children: <Widget>[
          Expanded(
            child: Text(
              state.outputDirectory.isEmpty
                  ? '输出目录：默认（应用数据目录 / output）'
                  : '输出目录：${state.outputDirectory}',
              style: const TextStyle(fontSize: 12),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: () async {
              final String? dir =
                  await state.picker.pickOutputDirectory(context);
              if (dir != null) state.outputDirectory = dir;
            },
            child: const Text('更改'),
          ),
        ],
      );

  Widget _batchCard(AppState state) {
    return SectionCard(
      title: '批量导出',
      subtitle: '选一个文件夹，把里面所有动态照片按当前设置重新导出',
      icon: Icons.library_add_check_outlined,
      trailing: TextButton(
        onPressed: _busy ? null : _scanFolder,
        child: const Text('选择文件夹'),
      ),
      child: _batchSources.isEmpty
          ? const EmptyHint(
              icon: Icons.folder_copy_outlined,
              title: '尚未扫描文件夹',
              description: '会自动识别目录里的单文件动态照片，普通 JPG 会被跳过',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ..._batchSources.take(6).map((MediaFile f) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.check_circle_rounded,
                        color: Theme.of(context).colorScheme.primary,
                        size: 20,
                      ),
                      title: Text(f.name,
                          style: const TextStyle(fontSize: 13.5)),
                      subtitle: Text(
                        ByteUtils.humanSize(f.size),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    )),
                if (_batchSources.length > 6)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '… 共 ${_batchSources.length} 个动态照片',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: (_busy || _batchSources.isEmpty) ? null : _runBatch,
                  icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                  label: Text('批量导出 ${_batchSources.length} 个'),
                ),
              ],
            ),
    );
  }

  Widget _resultCard(AppState state, MergeResult result) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ResultBanner(
          success: true,
          title: '已生成单文件 ${result.outputName}（${ByteUtils.humanSize(result.size)}）',
          details: result.notes,
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '容器结构',
          icon: Icons.data_object_rounded,
          child: Text(
            result.info.summary,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.7,
              fontFamily: 'monospace',
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _merge(),
                icon: const Icon(Icons.save_alt_rounded, size: 18),
                label: const Text('再次导出'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _saveToAlbum,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('保存到相册'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _bottomBar(AppState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool ready = _imageBytes != null && _videoBytes != null && !_busy;
    return Container(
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
                    child: Text(
                      _stage.isEmpty ? '处理中…' : _stage,
                      style: const TextStyle(fontSize: 12.5),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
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
                onPressed: ready ? () => _merge() : null,
                icon: const Icon(Icons.auto_fix_high_rounded),
                label: Text(ready ? '导出单文件' : '请先选择动态照片'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatDate(DateTime d) =>
      '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';

  static String _two(int v) => v.toString().padLeft(2, '0');
}

/// 供外部（首页快捷入口）触发合成，占位保持接口稳定。
const String kComposeHint = '选择封面图与视频后即可合成单个动态照片文件';
