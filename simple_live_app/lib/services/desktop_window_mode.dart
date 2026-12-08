import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

class DesktopWindowMode {
  static const channel = MethodChannel('simple_live/window_chrome');

  static Future<bool> isFullScreen() async {
    if (!Platform.isWindows) return windowManager.isFullScreen();
    return (await channel.invokeMethod<bool>('isFullScreen'))!;
  }

  static Future<void> setFullScreen(bool enabled) => Platform.isWindows
      ? channel.invokeMethod<void>('setFullScreen', {'isFullScreen': enabled})
      : windowManager.setFullScreen(enabled);

  static Future<void> setCompact(bool enabled) =>
      channel.invokeMethod<void>('setCompact', enabled);
}
