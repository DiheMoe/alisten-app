import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract interface class SystemSettings {
  Future<bool> openNotificationSettings();

  /// 系统现在有没有托盘可以收窗口。Linux 上取决于桌面环境，运行期间也会变。
  Future<bool> canMinimizeToTray();

  Future<void> setMinimizeToTrayOnClose(bool enabled);
}

final systemSettingsProvider = Provider<SystemSettings>((ref) {
  throw UnimplementedError('systemSettings 未注入');
});

/// 用到它的页面每次打开都重新问一次。
final canMinimizeToTrayProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(systemSettingsProvider).canMinimizeToTray(),
);
