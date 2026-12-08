/// 直播累积延迟自动微倍速追帧状态机。
///
/// 通过滞回阈值和连续采样确认，避免网络短暂波动导致播放倍速频繁抖动：
/// - 相对起播时的延迟连续达到 8 秒：1.08x 温和追帧
/// - 相对起播时的延迟连续达到 14 秒：1.15x 加速追帧（低端机禁用，上限 1.08x）
/// - 延迟回落到 3 秒以下，或处于缓冲/非播放状态：恢复 1.0x
/// - 单次加速最长 30 秒，达到上限后强制回到 1.0x 并冷却 60 秒
class LiveCatchupController {
  LiveCatchupController({
    this.mildThresholdSeconds = 8.0,
    this.severeThresholdSeconds = 14.0,
    this.restoreThresholdSeconds = 3.0,
    this.mildRate = 1.08,
    this.severeRate = 1.15,
    this.confirmSamples = 2,
    this.maxBoostDuration = const Duration(seconds: 30),
    this.cooldownDuration = const Duration(seconds: 60),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final double mildThresholdSeconds;
  final double severeThresholdSeconds;
  final double restoreThresholdSeconds;
  final double mildRate;
  final double severeRate;
  final int confirmSamples;
  final Duration maxBoostDuration;
  final Duration cooldownDuration;
  final DateTime Function() _now;

  double _currentRate = 1.0;
  int _mildSamples = 0;
  int _severeSamples = 0;
  DateTime? _boostStartedAt;
  DateTime? _cooldownUntil;

  double get currentRate => _currentRate;
  bool get isInCooldown {
    final until = _cooldownUntil;
    return until != null && _now().isBefore(until);
  }

  double evaluate(
    double? lagSeconds, {
    required bool enabled,
    required bool buffering,
    required bool active,
    bool allowSevere = true,
  }) {
    if (!enabled ||
        buffering ||
        !active ||
        lagSeconds == null ||
        !lagSeconds.isFinite) {
      _stopBoost();
      return _currentRate;
    }

    final current = _now();
    final cooldownUntil = _cooldownUntil;
    if (cooldownUntil != null) {
      if (current.isBefore(cooldownUntil)) {
        _stopBoost();
        return _currentRate;
      }
      _cooldownUntil = null;
    }

    final boostStartedAt = _boostStartedAt;
    if (_currentRate > 1.0 &&
        boostStartedAt != null &&
        current.difference(boostStartedAt) >= maxBoostDuration) {
      _stopBoost();
      _cooldownUntil = current.add(cooldownDuration);
      return _currentRate;
    }

    if (lagSeconds <= restoreThresholdSeconds) {
      _stopBoost();
      return _currentRate;
    }

    final previousRate = _currentRate;
    if (lagSeconds >= severeThresholdSeconds) {
      _mildSamples++;
      if (allowSevere) {
        _severeSamples++;
        if (_severeSamples >= confirmSamples) {
          _currentRate = severeRate;
        } else if (_mildSamples >= confirmSamples && _currentRate < mildRate) {
          _currentRate = mildRate;
        }
      } else {
        _severeSamples = 0;
        if (_mildSamples >= confirmSamples) {
          _currentRate = mildRate;
        }
      }
    } else if (lagSeconds >= mildThresholdSeconds) {
      _severeSamples = 0;
      _mildSamples++;
      if (_mildSamples >= confirmSamples) {
        _currentRate = mildRate;
      }
    } else {
      // 处于回落区间（restoreThresholdSeconds < cache < mildThresholdSeconds）：
      // 清零加速计数；若正处于高档追帧，先降到温和追帧直至追平。
      _severeSamples = 0;
      _mildSamples = 0;
      if (_currentRate > mildRate) {
        _currentRate = mildRate;
      }
    }

    if (previousRate <= 1.0 && _currentRate > 1.0) {
      _boostStartedAt = current;
    }
    return _currentRate;
  }

  void _stopBoost() {
    _currentRate = 1.0;
    _mildSamples = 0;
    _severeSamples = 0;
    _boostStartedAt = null;
  }

  void reset() {
    _stopBoost();
    _cooldownUntil = null;
  }
}
