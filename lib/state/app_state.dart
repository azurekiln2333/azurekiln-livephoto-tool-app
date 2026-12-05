import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../platform/file_picker_service.dart';
import '../platform/media_gateway.dart';

/// 全局应用状态：主题、默认输出策略、输出目录。
///
/// 设置持久化到应用沙箱中的 `settings.json`，鸿蒙与桌面行为一致。
class AppState extends ChangeNotifier {
  AppState(this.gateway);

  final MediaGateway gateway;
  late final FilePickerService picker = FilePickerService(gateway);

  ThemeMode _themeMode = ThemeMode.system;
  int _seedIndex = 0;
  ContainerStrategy _strategy = ContainerStrategy.hybrid;
  bool _reuseSourceExtras = true;
  String _captureId = '';
  String _outputDirectory = '';
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  int get seedIndex => _seedIndex;
  ContainerStrategy get strategy => _strategy;
  bool get reuseSourceExtras => _reuseSourceExtras;
  String get captureId => _captureId;
  String get outputDirectory => _outputDirectory;
  bool get loaded => _loaded;

  set themeMode(ThemeMode value) {
    if (_themeMode == value) return;
    _themeMode = value;
    _persist();
    notifyListeners();
  }

  set seedIndex(int value) {
    if (_seedIndex == value) return;
    _seedIndex = value;
    _persist();
    notifyListeners();
  }

  set strategy(ContainerStrategy value) {
    if (_strategy == value) return;
    _strategy = value;
    _persist();
    notifyListeners();
  }

  set reuseSourceExtras(bool value) {
    if (_reuseSourceExtras == value) return;
    _reuseSourceExtras = value;
    _persist();
    notifyListeners();
  }

  set captureId(String value) {
    if (_captureId == value) return;
    _captureId = value;
    _persist();
    notifyListeners();
  }

  set outputDirectory(String value) {
    if (_outputDirectory == value) return;
    _outputDirectory = value;
    _persist();
    notifyListeners();
  }

  /// 当前生效的输出目录（未设置时给一个合理默认值）。
  Future<String> effectiveOutputDirectory() async {
    if (_outputDirectory.isNotEmpty) return _outputDirectory;
    final AppDirs dirs = await gateway.dirs();
    final String fallback =
        '${dirs.files}${Platform.pathSeparator}output';
    return fallback;
  }

  MergeOptions get mergeOptions => MergeOptions(
        strategy: _strategy,
        captureId: _captureId.trim().isEmpty ? null : _captureId.trim(),
        reuseSourceExtras: _reuseSourceExtras,
      );

  Future<void> load() async {
    try {
      final AppDirs dirs = await gateway.dirs();
      final File file = File('${dirs.files}${Platform.pathSeparator}settings.json');
      if (file.existsSync()) {
        final Map<String, dynamic> json =
            jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        _themeMode = ThemeMode.values.firstWhere(
          (ThemeMode m) => m.name == json['themeMode'],
          orElse: () => ThemeMode.system,
        );
        _seedIndex = (json['seedIndex'] as num?)?.toInt() ?? 0;
        _strategy = ContainerStrategy.values.firstWhere(
          (ContainerStrategy s) => s.name == json['strategy'],
          orElse: () => ContainerStrategy.hybrid,
        );
        _reuseSourceExtras = json['reuseSourceExtras'] as bool? ?? true;
        _captureId = json['captureId'] as String? ?? '';
        _outputDirectory = json['outputDirectory'] as String? ?? '';
      }
    } catch (_) {
      // 配置损坏时回落到默认值即可
    }
    _loaded = true;
    notifyListeners();
  }

  void _persist() {
    // 立即返回，避免在 setter 里阻塞界面
    Future<void>(() async {
      try {
        final AppDirs dirs = await gateway.dirs();
        final File file = File('${dirs.files}${Platform.pathSeparator}settings.json');
        if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
        file.writeAsStringSync(jsonEncode(<String, Object?>{
          'themeMode': _themeMode.name,
          'seedIndex': _seedIndex,
          'strategy': _strategy.name,
          'reuseSourceExtras': _reuseSourceExtras,
          'captureId': _captureId,
          'outputDirectory': _outputDirectory,
        }));
      } catch (_) {
        // 持久化失败不影响使用
      }
    });
  }
}

/// 把 [AppState] 注入控件树。
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) {
    final AppScope? scope =
        context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, '未找到 AppScope，请确认已包裹在 AppScope 中');
    return scope!.notifier!;
  }
}
