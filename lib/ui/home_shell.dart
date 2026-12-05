import 'package:flutter/material.dart';

import 'pages/home_page.dart';

/// 应用外壳。
///
/// 首页是工具宫格，每个工具用 `Navigator.push` 打开成独立页面 ——
/// 工具之间没有共享状态，用压栈比用底部导航更贴近「工具箱」的心智模型，
/// 也让以后加工具不需要再动导航结构。
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) => const HomePage();
}
