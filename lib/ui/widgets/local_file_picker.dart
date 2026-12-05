import 'dart:io';

import 'package:flutter/material.dart';

/// 内置文件浏览器。
///
/// 桌面端没有引入第三方文件选择插件，这里用一个自绘的 MD3 对话框完成
/// 选文件 / 选目录，鸿蒙端原生选择器不可用时也会回退到这里。
class LocalFilePicker extends StatefulWidget {
  const LocalFilePicker({
    super.key,
    required this.title,
    required this.extensions,
    this.allowMultiple = false,
    this.directoryOnly = false,
    this.initialDirectory,
    this.confirmLabel,
  });

  final String title;

  /// 允许的扩展名（小写、含点）。为空表示不限制。
  final List<String> extensions;
  final bool allowMultiple;
  final bool directoryOnly;
  final String? initialDirectory;
  final String? confirmLabel;

  /// 选择文件，返回绝对路径列表。
  static Future<List<String>?> pickFiles(
    BuildContext context, {
    required String title,
    required List<String> extensions,
    bool allowMultiple = false,
    String? initialDirectory,
  }) {
    return showDialog<List<String>>(
      context: context,
      builder: (BuildContext ctx) => LocalFilePicker(
        title: title,
        extensions: extensions,
        allowMultiple: allowMultiple,
        initialDirectory: initialDirectory,
      ),
    );
  }

  /// 选择目录，返回绝对路径。
  static Future<String?> pickDirectory(
    BuildContext context, {
    required String title,
    String? initialDirectory,
  }) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => LocalFilePicker(
        title: title,
        extensions: const <String>[],
        directoryOnly: true,
        initialDirectory: initialDirectory,
        confirmLabel: '选择此文件夹',
      ),
    );
  }

  @override
  State<LocalFilePicker> createState() => _LocalFilePickerState();
}

class _LocalFilePickerState extends State<LocalFilePicker> {
  late Directory _current;
  late TextEditingController _pathController;
  final Set<String> _selected = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _current = Directory(_defaultStart());
    _pathController = TextEditingController(text: _current.path);
    _selected.clear();
  }

  String _defaultStart() {
    final String? given = widget.initialDirectory;
    if (given != null && given.isNotEmpty && Directory(given).existsSync()) {
      return given;
    }
    final Map<String, String> env = Platform.environment;
    final String home = env['USERPROFILE'] ?? env['HOME'] ?? Directory.current.path;
    return home;
  }

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  List<FileSystemEntity> _entries() {
    try {
      final List<FileSystemEntity> all = _current.listSync();
      final List<FileSystemEntity> dirs = all
          .whereType<Directory>()
          .where((Directory d) => !_isHidden(d.path))
          .toList()
        ..sort((Directory a, Directory b) => a.path.compareTo(b.path));
      if (widget.directoryOnly) return dirs;
      final List<FileSystemEntity> files = all
          .whereType<File>()
          .where((File f) => _matches(f.path))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));
      return <FileSystemEntity>[...dirs, ...files];
    } on FileSystemException catch (e) {
      _error = '无法读取目录：${e.message}';
      return <FileSystemEntity>[];
    }
  }

  bool _isHidden(String path) {
    final String name = _name(path);
    return name.startsWith('.') || name.startsWith(r'$');
  }

  bool _matches(String path) {
    if (widget.extensions.isEmpty) return true;
    final String lower = path.toLowerCase();
    return widget.extensions.any((String ext) => lower.endsWith(ext));
  }

  String _name(String path) => path.split(RegExp(r'[\\/]')).where((String s) => s.isNotEmpty).last;

  void _enter(String path) {
    setState(() {
      _current = Directory(path);
      _pathController.text = path;
      _selected.clear();
      _error = null;
    });
  }

  void _goUp() {
    final Directory parent = _current.parent;
    if (parent.path == _current.path) return;
    _enter(parent.path);
  }

  void _toggle(String path) {
    setState(() {
      if (widget.allowMultiple) {
        if (!_selected.remove(path)) _selected.add(path);
      } else {
        _selected
          ..clear()
          ..add(path);
      }
    });
  }

  void _confirm() {
    if (widget.directoryOnly) {
      Navigator.of(context).pop(_current.path);
      return;
    }
    if (_selected.isEmpty) return;
    Navigator.of(context).pop(_selected.toList());
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<FileSystemEntity> entries = _entries();
    final String home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;

    final List<(String, String)> quick = <(String, String)>[
      ('主页', home),
      ('桌面', '$home${Platform.pathSeparator}Desktop'),
      ('下载', '$home${Platform.pathSeparator}Downloads'),
      ('图片', '$home${Platform.pathSeparator}Pictures'),
    ].where(((String, String) e) => Directory(e.$2).existsSync()).toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
              child: Row(
                children: <Widget>[
                  Icon(Icons.folder_open_rounded, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(widget.title,
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  IconButton(
                    tooltip: '返回上一级',
                    onPressed: _goUp,
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: TextField(
                controller: _pathController,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.route_rounded),
                  isDense: true,
                  hintText: '输入路径后回车跳转',
                ),
                onSubmitted: (String value) {
                  if (Directory(value).existsSync()) {
                    _enter(value);
                  } else {
                    setState(() => _error = '目录不存在：$value');
                  }
                },
              ),
            ),
            if (quick.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Wrap(
                  spacing: 8,
                  children: quick
                      .map(((String, String) e) => ActionChip(
                            avatar: const Icon(Icons.place_outlined, size: 18),
                            label: Text(e.$1),
                            onPressed: () => _enter(e.$2),
                          ))
                      .toList(),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Text(
                  _error!,
                  style: TextStyle(color: scheme.error, fontSize: 13),
                ),
              ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? Center(
                      child: Text(
                        widget.directoryOnly ? '这个文件夹里没有子文件夹' : '这里没有符合条件的文件',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: entries.length,
                      itemBuilder: (BuildContext context, int index) {
                        final FileSystemEntity entity = entries[index];
                        final bool isDir = entity is Directory;
                        final String name = _name(entity.path);
                        final bool selected = _selected.contains(entity.path);
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            isDir
                                ? Icons.folder_rounded
                                : (widget.directoryOnly
                                    ? Icons.insert_drive_file_outlined
                                    : Icons.image_rounded),
                            color: isDir ? scheme.primary : scheme.onSurfaceVariant,
                          ),
                          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: isDir
                              ? null
                              : Text(_formatSize(File(entity.path).lengthSync()),
                                  style: const TextStyle(fontSize: 11)),
                          trailing: selected
                              ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                              : null,
                          selected: selected,
                          onTap: () => isDir ? _enter(entity.path) : _toggle(entity.path),
                          onLongPress: isDir ? () => _toggle(entity.path) : null,
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Row(
                children: <Widget>[
                  if (!widget.directoryOnly)
                    Text(
                      '已选 ${_selected.length} 项',
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _selected.isEmpty && !widget.directoryOnly ? null : _confirm,
                    child: Text(widget.directoryOnly
                        ? (widget.confirmLabel ?? '选择')
                        : '确定'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const List<String> units = <String>['KB', 'MB', 'GB'];
    double v = bytes / 1024;
    int u = 0;
    while (v >= 1024 && u < units.length - 1) {
      v /= 1024;
      u++;
    }
    return '${v.toStringAsFixed(1)} ${units[u]}';
  }
}
