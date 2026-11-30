import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';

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
  /// 长按确认键的计时：未触发前可在 KeyUp 取消，触发后改走长按回调
  Timer? _longSelectTimer;
  bool _longSelectFired = false;

  bool _isConfirmKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;

  /// 确认键按下：未配置长按回调时立即触发 onTap（保持原行为）；
  /// 配置长按回调时启动计时，短按延迟到 KeyUp 再触发，长按到时触发 onLongSelect
  KeyEventResult _handleConfirmDown() {
    if (widget.onTap == null) {
      return KeyEventResult.ignored;
    }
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

  /// 确认键松开：长按已触发则只复位；否则按短按触发 onTap
  KeyEventResult _handleConfirmUp() {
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

  @override
  void dispose() {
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
