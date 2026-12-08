import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 带轻量平滑旋转动画的刷新按钮：
/// - 点击后立即响应并旋转，无需等待异步请求；
/// - 刷新迅速结束时顺滑转完当前半/整圈再缓停归位，避免闪断；
/// - 刷新期间屏蔽重复点击，空闲时完全停止 Ticker 零后台开销。
class RotatingRefreshButton extends StatefulWidget {
  const RotatingRefreshButton({
    super.key,
    required this.refreshing,
    this.onPressed,
    this.iconSize = 22.0,
    this.color,
    this.tooltip = '刷新',
    this.padding,
    this.constraints,
    this.visibilityListenable,
  });

  final bool refreshing;
  final VoidCallback? onPressed;
  final double iconSize;
  final Color? color;
  final String tooltip;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final ValueListenable<bool>? visibilityListenable;

  @override
  State<RotatingRefreshButton> createState() => _RotatingRefreshButtonState();
}

class _RotatingRefreshButtonState extends State<RotatingRefreshButton>
    with SingleTickerProviderStateMixin {
  static const Duration _cycleDuration = Duration(milliseconds: 720);
  late final AnimationController _controller;
  bool _pendingSettle = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _cycleDuration,
    );
    _controller.addStatusListener(_handleAnimationStatus);
    if (widget.refreshing) {
      _controller.repeat();
    }
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed) {
      if (widget.refreshing) {
        _pendingSettle = false;
        _controller.repeat();
      } else if (_pendingSettle) {
        _pendingSettle = false;
        _controller.value = 0.0;
      }
    }
  }

  @override
  void didUpdateWidget(covariant RotatingRefreshButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshing == oldWidget.refreshing) return;
    if (widget.refreshing) {
      _pendingSettle = false;
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      _finishCurrentCycle();
    }
  }

  void _finishCurrentCycle() {
    if (!_controller.isAnimating && _controller.value == 0.0) {
      _pendingSettle = false;
      return;
    }
    final remaining = (1.0 - _controller.value).clamp(0.15, 1.0);
    _pendingSettle = true;
    _controller.animateTo(
      1.0,
      duration: Duration(
        milliseconds:
            (_cycleDuration.inMilliseconds * remaining).round().clamp(140, 620),
      ),
      curve: Curves.easeOutCubic,
    );
  }

  void _handlePressed() {
    if (widget.refreshing) return;
    _pendingSettle = true;
    if (!_controller.isAnimating) {
      _controller.forward(from: 0.0);
    }
    widget.onPressed?.call();
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      padding: widget.padding,
      constraints: widget.constraints,
      tooltip: widget.refreshing ? '正在刷新…' : widget.tooltip,
      onPressed: widget.onPressed == null ? null : _handlePressed,
      icon: RotationTransition(
        turns: _controller,
        child: Icon(
          Icons.refresh,
          size: widget.iconSize,
          color: widget.color,
        ),
      ),
    );
    final visibility = widget.visibilityListenable;
    if (visibility == null) return button;
    return ValueListenableBuilder<bool>(
      valueListenable: visibility,
      builder: (_, visible, child) =>
          TickerMode(enabled: visible, child: child!),
      child: button,
    );
  }
}
