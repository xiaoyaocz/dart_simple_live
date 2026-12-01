import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/services/native_key_service.dart';

typedef FocusOnKeyDownCallback = KeyEventResult Function();

/// 高亮组件
class HighlightWidget extends StatefulWidget {
  final AppFocusNode focusNode;
  final Widget child;
  final FocusOnKeyDownCallback? onUpKey;
  final FocusOnKeyDownCallback? onDownKey;
  final FocusOnKeyDownCallback? onLeftKey;
  final FocusOnKeyDownCallback? onRightKey;
  final Function(bool)? onFocusChange;
  final Function()? onTap;

  /// 长按确认键（enter/select/space）回调；为空时确认键保持"按下即触发 onTap"
  final VoidCallback? onLongSelect;
  final Color foucsedColor;
  final Color color;
  final bool autofocus;
  final BorderRadius? borderRadius;
  final double order;
  final bool selected;
  const HighlightWidget({
    required this.focusNode,
    required this.child,
    this.onUpKey,
    this.onDownKey,
    this.onLeftKey,
    this.onRightKey,
    this.onFocusChange,
    this.onTap,
    this.onLongSelect,
    this.autofocus = false,
    this.selected = false,
    this.borderRadius,
    this.order = 0.0,
    this.color = Colors.transparent,
    this.foucsedColor = Colors.white,
    Key? key,
  }) : super(key: key);

  @override
  State<HighlightWidget> createState() => _HighlightWidgetState();
}

class _HighlightWidgetState extends State<HighlightWidget> {
  /// 桌面端长按确认键的计时：未触发前可在 KeyUp 取消，触发后走长按回调
  Timer? _longSelectTimer;
  bool _longSelectFired = false;

  /// Android 端原生系统长按订阅
  StreamSubscription<int>? _nativeLongPressSub;
  bool _confirmHeld = false;
  bool _nativeLongPressFired = false;

  bool get _useNativeLongPress => NativeKeyService.instance.supported;

  bool _isConfirmKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;

  @override
  void initState() {
    super.initState();
    if (_useNativeLongPress) {
      _nativeLongPressSub = NativeKeyService.instance.onLongPress.listen(
        _handleNativeLongPress,
      );
    }
  }

  /// 确认键按下：按平台选择长按判定方式
  KeyEventResult _handleConfirmDown() {
    if (widget.onTap == null) {
      return KeyEventResult.ignored;
    }
    return _useNativeLongPress
        ? _handleConfirmDownNative()
        : _handleConfirmDownTimer();
  }

  // ===== Android 原生系统长按路径 =====

  KeyEventResult _handleConfirmDownNative() {
    // 未配置长按回调时立即触发 onTap，保持原行为
    if (widget.onLongSelect == null) {
      widget.onTap!();
      return KeyEventResult.handled;
    }
    _confirmHeld = true;
    _nativeLongPressFired = false;
    return KeyEventResult.handled;
  }

  void _handleNativeLongPress(int keyCode) {
    if (!_confirmHeld ||
        !NativeKeyService.isConfirmKeyCode(keyCode) ||
        !widget.focusNode.hasFocus) {
      return;
    }
    _nativeLongPressFired = true;
    widget.onLongSelect!();
  }

  KeyEventResult _handleConfirmUpNative() {
    _confirmHeld = false;
    if (widget.onLongSelect == null) {
      return KeyEventResult.ignored;
    }
    // 长按已由原生事件触发，松开只复位
    if (_nativeLongPressFired) {
      _nativeLongPressFired = false;
      return KeyEventResult.handled;
    }
    if (widget.onTap == null) {
      return KeyEventResult.ignored;
    }
    widget.onTap!();
    return KeyEventResult.handled;
  }

  // ===== 桌面 Timer 长按路径（保留原逻辑） =====

  KeyEventResult _handleConfirmDownTimer() {
    if (widget.onLongSelect == null) {
      widget.onTap!();
      return KeyEventResult.handled;
    }
    _longSelectFired = false;
    _longSelectTimer?.cancel();
    _longSelectTimer = Timer(kLongPressTimeout, () {
      _longSelectTimer = null;
      _longSelectFired = true;
      widget.onLongSelect!();
    });
    return KeyEventResult.handled;
  }

  KeyEventResult _handleConfirmUpTimer() {
    _longSelectTimer?.cancel();
    _longSelectTimer = null;
    if (widget.onLongSelect == null) {
      return KeyEventResult.ignored;
    }
    if (_longSelectFired) {
      _longSelectFired = false;
      return KeyEventResult.handled;
    }
    if (widget.onTap == null) {
      return KeyEventResult.ignored;
    }
    widget.onTap!();
    return KeyEventResult.handled;
  }

  /// 确认键松开：按平台选择对应处理
  KeyEventResult _handleConfirmUp() {
    return _useNativeLongPress
        ? _handleConfirmUpNative()
        : _handleConfirmUpTimer();
  }

  @override
  void dispose() {
    _nativeLongPressSub?.cancel();
    _longSelectTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusTraversalOrder(
      order: NumericFocusOrder(widget.order),
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onFocusChange: widget.onFocusChange,
        onKeyEvent: (node, e) {
          final key = e.logicalKey;
          if (e is KeyDownEvent) {
            if (key == LogicalKeyboardKey.arrowRight) {
              return widget.onRightKey?.call() ?? KeyEventResult.ignored;
            }
            if (key == LogicalKeyboardKey.arrowLeft) {
              return widget.onLeftKey?.call() ?? KeyEventResult.ignored;
            }
            if (key == LogicalKeyboardKey.arrowUp) {
              return widget.onUpKey?.call() ?? KeyEventResult.ignored;
            }
            if (key == LogicalKeyboardKey.arrowDown) {
              return widget.onDownKey?.call() ?? KeyEventResult.ignored;
            }
            if (_isConfirmKey(key)) {
              return _handleConfirmDown();
            }
          }
          if (e is KeyUpEvent && _isConfirmKey(key)) {
            return _handleConfirmUp();
          }

          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: Obx(
            () => AnimatedScale(
              scale: widget.focusNode.isFoucsed.value ? 1.1 : 1,
              duration: const Duration(milliseconds: 200),
              child: GestureDetector(
                onTap: widget.onTap,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: widget.borderRadius,
                    boxShadow: widget.focusNode.isFoucsed.value
                        ? AppStyle.highlightShadow
                        : null,
                    color: (widget.focusNode.isFoucsed.value ||
                            widget.selected)
                        ? widget.foucsedColor
                        : widget.color,
                  ),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
