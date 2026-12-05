import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../tools/tool_registry.dart';
import 'format_guide_page.dart';
import 'settings_page.dart';

/// 首页：工具宫格。
///
/// 每个工具是一张 MD3 色调卡片，点进去是一个独立页面。新增工具只要在
/// [ToolRegistry] 里加一条，这里会自动多出一张卡片。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('图片工具箱'),
        actions: <Widget>[
          IconButton(
            tooltip: '容器格式说明',
            onPressed: () => _push(context, (BuildContext _) => const FormatGuidePage()),
            icon: const Icon(Icons.menu_book_outlined),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: () => _push(context, (BuildContext _) => const SettingsPage()),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: <Widget>[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverToBoxAdapter(
              child: _PlatformBanner(
                platformName: state.gateway.platformName,
                native: state.gateway.isNative,
              ),
            ),
          ),
          for (final ToolCategory category in ToolCategory.values) ...<Widget>[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
              sliver: SliverToBoxAdapter(
                child: _SectionHeader(category: category),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                // 用固定行高而不是宽高比：卡片高度不该随屏幕宽度一起放大，
                // 否则宽屏上每张卡会空出一大片。
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 240,
                  mainAxisExtent: 152,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (BuildContext context, int index) {
                    final ToolEntry tool = ToolRegistry.byCategory(category)[index];
                    return _ToolCard(
                      tool: tool,
                      onTap: () => _push(context, tool.builder),
                    );
                  },
                  childCount: ToolRegistry.byCategory(category).length,
                ),
              ),
            ),
          ],
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
            sliver: SliverToBoxAdapter(
              child: Text(
                '全部处理都在本机完成，不联网、不上传。\n'
                '动态照片工具输出的是单个 .jpg 文件，相册会直接识别成动态照片。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.6,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static void _push(BuildContext context, WidgetBuilder builder) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: builder),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.category});

  final ToolCategory category;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(category.label, style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(
          category.description,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// 顶部平台提示：告诉用户当前跑在鸿蒙还是桌面，以及相册能力有没有打开。
class _PlatformBanner extends StatelessWidget {
  const _PlatformBanner({required this.platformName, required this.native});

  final String platformName;
  final bool native;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color bg = native ? scheme.primaryContainer : scheme.surfaceContainerHighest;
    final Color fg = native ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: <Widget>[
          Icon(native ? Icons.phone_android_rounded : Icons.desktop_windows_rounded,
              size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              native
                  ? '$platformName · 已接入系统相册，可直接保存为动态照片'
                  : '$platformName · 使用内置文件浏览器选择文件',
              style: TextStyle(fontSize: 12, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个工具卡片。
class _ToolCard extends StatelessWidget {
  const _ToolCard({required this.tool, required this.onTap});

  final ToolEntry tool;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final (Color bg, Color fg) = tool.resolve(scheme);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(tool.icon, size: 22, color: fg),
                  ),
                  const Spacer(),
                  if (tool.badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        tool.badge!,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Text(
                tool.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                tool.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
