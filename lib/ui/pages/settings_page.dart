import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../widgets/common.dart';
import 'format_guide_page.dart';

/// 设置页：主题、默认输出策略、关于信息。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static const String appVersion = '1.0.0';

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: <Widget>[
          SectionCard(
            title: '外观',
            icon: Icons.palette_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SegmentedButton<ThemeMode>(
                  segments: const <ButtonSegment<ThemeMode>>[
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.system,
                      label: Text('跟随系统'),
                      icon: Icon(Icons.brightness_auto_rounded, size: 16),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.light,
                      label: Text('浅色'),
                      icon: Icon(Icons.light_mode_rounded, size: 16),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.dark,
                      label: Text('深色'),
                      icon: Icon(Icons.dark_mode_rounded, size: 16),
                    ),
                  ],
                  selected: <ThemeMode>{state.themeMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (Set<ThemeMode> v) => state.themeMode = v.first,
                ),
                const SizedBox(height: 20),
                const Text('主题色', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: List<Widget>.generate(AppTheme.seeds.length, (int i) {
                    final SeedOption seed = AppTheme.seeds[i];
                    final bool selected = state.seedIndex == i;
                    return Tooltip(
                      message: seed.name,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => state.seedIndex = i,
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: seed.color,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected ? scheme.onSurface : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: selected
                              ? const Icon(Icons.check_rounded,
                                  color: Colors.white, size: 20)
                              : null,
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '默认合成策略',
            subtitle: '合成页可以单独覆盖这里的设置',
            icon: Icons.tune_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SegmentedButton<ContainerStrategy>(
                  segments: ContainerStrategy.values
                      .map((ContainerStrategy s) => ButtonSegment<ContainerStrategy>(
                            value: s,
                            label: Text(s.label, style: const TextStyle(fontSize: 12)),
                          ))
                      .toList(),
                  selected: <ContainerStrategy>{state.strategy},
                  showSelectedIcon: false,
                  onSelectionChanged: (Set<ContainerStrategy> v) => state.strategy = v.first,
                ),
                const SizedBox(height: 10),
                Text(
                  state.strategy.description,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '存储',
            icon: Icons.folder_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                FutureBuilder<String>(
                  future: state.effectiveOutputDirectory(),
                  builder: (BuildContext context, AsyncSnapshot<String> snapshot) {
                    return SelectableText(
                      snapshot.data ?? '读取中…',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    if (!state.gateway.isNative)
                      OutlinedButton.icon(
                        onPressed: () async {
                          final String? dir =
                              await state.picker.pickOutputDirectory(context);
                          if (dir != null) state.outputDirectory = dir;
                        },
                        icon: const Icon(Icons.drive_file_move_outline, size: 18),
                        label: const Text('更改输出目录'),
                      ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await state.gateway.clearTemp();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已清理临时文件')),
                          );
                        }
                      },
                      icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                      label: const Text('清理临时文件'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SectionCard(
            title: '关于',
            icon: Icons.info_outline_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const InfoRow(label: '名称', value: '动态照片工坊'),
                const InfoRow(label: '版本', value: appVersion),
                InfoRow(label: '运行平台', value: state.gateway.platformName),
                InfoRow(
                  label: '文件通道',
                  value: state.gateway.isNative ? '鸿蒙原生 MethodChannel' : '本地文件系统',
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('动态照片格式说明'),
                  subtitle: const Text('单文件容器结构、兼容性取舍'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FormatGuidePage(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
