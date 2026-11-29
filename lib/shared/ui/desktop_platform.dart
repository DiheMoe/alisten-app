import 'package:flutter/foundation.dart';

// 发布构建里按目标系统算成常量，桌面专用的界面不会编进手机的安装包。
@pragma('vm:platform-const-if', !kDebugMode)
bool get isDesktopPlatform {
  final platform = defaultTargetPlatform;
  return platform == TargetPlatform.linux ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.macOS;
}

@pragma('vm:platform-const-if', !kDebugMode)
bool get isWindowsDesktop => defaultTargetPlatform == TargetPlatform.windows;

/// 原生壳把窗口交给应用自己管的系统：没有系统标题栏，窗口可以收进托盘。
@pragma('vm:platform-const-if', !kDebugMode)
bool get hasWindowControl {
  final platform = defaultTargetPlatform;
  return platform == TargetPlatform.windows || platform == TargetPlatform.linux;
}
