import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 原生按键长按服务。
///
/// Android 端由 MainActivity 在系统 longPressTimeout 到点后通过
/// MethodChannel 推送一次长按事件，参数为 Android keyCode。
/// 这里只做通道封装与事件广播，不做任何业务判断。
/// 桌面端无对应原生实现，[supported] 为 false，调用方回退到 Dart 计时。
class NativeKeyService {
  NativeKeyService._internal() {
    if (supported) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  static final NativeKeyService instance = NativeKeyService._internal();

  static const MethodChannel _channel =
      MethodChannel('simple_live_tv/key_event');

  final StreamController<int> _longPressController =
      StreamController<int>.broadcast();

  /// 系统判定的长按事件，回调值为 Android keyCode。
  Stream<int> get onLongPress => _longPressController.stream;

  bool get supported => Platform.isAndroid;

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onLongPress') {
      final args = call.arguments;
      if (args is Map && args['keyCode'] is int) {
        _longPressController.add(args['keyCode'] as int);
      }
    }
    return null;
  }

  // Android keyCode 常量，与 android.view.KeyEvent 对应
  static const int keycodeDpadLeft = 21;
  static const int keycodeDpadRight = 22;
  static const int keycodeDpadCenter = 23;
  static const int keycodeEnter = 66;
  static const int keycodeSpace = 62;
  static const int keycodeNumpadEnter = 160;

  static bool isConfirmKeyCode(int keyCode) =>
      keyCode == keycodeDpadCenter ||
      keyCode == keycodeEnter ||
      keyCode == keycodeSpace ||
      keyCode == keycodeNumpadEnter;

  static bool isLeftKeyCode(int keyCode) => keyCode == keycodeDpadLeft;

  static bool isRightKeyCode(int keyCode) => keyCode == keycodeDpadRight;
}
