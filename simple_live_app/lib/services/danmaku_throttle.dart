import 'dart:collection';

/// 屏幕弹幕限流器：在高并发弹幕洪峰下保护主线程绘制帧率。
///
/// - 仅控制视频上方 Canvas 弹幕，不影响聊天区记录；
/// - 本人发送的弹幕（[selfSend]）始终放行，不计入限流配额；
/// - 可选按 3s 滑动窗口消息热度动态限流（`clamp(rate * 0.6, 12, 32)` * 设备倍率）。
class DanmakuThrottle {
  DanmakuThrottle({
    this.maxPerSecond = 24,
    this.maxActiveOnScreen = 120,
    this.window = const Duration(seconds: 1),
    this.rateWindow = const Duration(seconds: 3),
    this.dynamicRate = false,
    double tierMultiplier = 1.0,
    DateTime Function()? now,
  })  : _tierMultiplier = tierMultiplier,
        _effectiveMaxActive = maxActiveOnScreen,
        _now = now ?? DateTime.now;

  final int maxPerSecond;
  final int maxActiveOnScreen;
  final Duration window;
  final Duration rateWindow;
  final bool dynamicRate;
  final DateTime Function() _now;
  final Queue<DateTime> _timestamps = Queue<DateTime>();
  final Queue<DateTime> _incomingWindow = Queue<DateTime>();

  double _tierMultiplier;
  int _effectiveMaxActive;
  double _overloadScale = 1.0;

  void setTierLimits({
    required double rateMultiplier,
    required int maxActiveOnScreen,
  }) {
    _tierMultiplier = rateMultiplier.clamp(0.3, 2.0);
    _effectiveMaxActive = maxActiveOnScreen.clamp(20, 240);
  }

  void setOverloadScale(double scale) {
    _overloadScale = scale.clamp(0.25, 1.0);
  }

  int get effectiveMaxActiveOnScreen =>
      (_effectiveMaxActive * _overloadScale).round().clamp(1, _effectiveMaxActive);

  void _pruneIncoming(DateTime current) {
    final cutoff = current.subtract(rateWindow);
    while (_incomingWindow.isNotEmpty &&
        !_incomingWindow.first.isAfter(cutoff)) {
      _incomingWindow.removeFirst();
    }
  }

  double currentIncomingRate([DateTime? at]) {
    final current = at ?? _now();
    _pruneIncoming(current);
    final seconds = rateWindow.inMilliseconds / 1000.0;
    if (seconds <= 0) return 0;
    return _incomingWindow.length / seconds;
  }

  int get effectiveMaxPerSecond {
    if (!dynamicRate) {
      return (maxPerSecond * _tierMultiplier * _overloadScale)
          .round()
          .clamp(1, maxPerSecond * 2);
    }
    final rate = currentIncomingRate(_now());
    final base = rate > maxPerSecond
        ? (rate * 0.6).clamp(12.0, 32.0)
        : maxPerSecond.toDouble();
    return (base * _tierMultiplier * _overloadScale).round().clamp(6, 32);
  }

  bool allow({
    required int activeOnScreen,
    bool selfSend = false,
  }) {
    if (selfSend) return true;
    final current = _now();
    if (dynamicRate) {
      _pruneIncoming(current);
      _incomingWindow.addLast(current);
    }

    if (activeOnScreen >= effectiveMaxActiveOnScreen) return false;

    final cutoff = current.subtract(window);
    while (_timestamps.isNotEmpty && !_timestamps.first.isAfter(cutoff)) {
      _timestamps.removeFirst();
    }
    if (_timestamps.length >= effectiveMaxPerSecond) return false;

    _timestamps.addLast(current);
    return true;
  }

  void reset() {
    _timestamps.clear();
    _incomingWindow.clear();
    _overloadScale = 1.0;
  }
}
