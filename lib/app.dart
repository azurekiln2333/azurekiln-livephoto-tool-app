import 'package:flutter/material.dart';

import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'ui/home_shell.dart';

/// 应用根组件。
class LivePhotoApp extends StatefulWidget {
  const LivePhotoApp({super.key, required this.state});

  final AppState state;

  @override
  State<LivePhotoApp> createState() => _LivePhotoAppState();
}

class _LivePhotoAppState extends State<LivePhotoApp> {
  @override
  void initState() {
    super.initState();
    widget.state.load();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (BuildContext context, Widget? _) {
        final Color seed =
            AppTheme.seeds[widget.state.seedIndex.clamp(0, AppTheme.seeds.length - 1)]
                .color;
        return AppScope(
          state: widget.state,
          child: MaterialApp(
            title: '动态照片工坊',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(seed),
            darkTheme: AppTheme.dark(seed),
            themeMode: widget.state.themeMode,
            home: const HomeShell(),
          ),
        );
      },
    );
  }
}
