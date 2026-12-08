enum AdaptiveQualityAction {
  none,
  downgrade,
  upgrade,
}

class AdaptiveQualityDecision {
  const AdaptiveQualityDecision.none()
      : action = AdaptiveQualityAction.none,
        targetIndex = null,
        originalIndex = null;

  const AdaptiveQualityDecision.downgrade({
    required this.targetIndex,
    required this.originalIndex,
  }) : action = AdaptiveQualityAction.downgrade;

  const AdaptiveQualityDecision.upgrade({
    required this.targetIndex,
    required this.originalIndex,
  }) : action = AdaptiveQualityAction.upgrade;

  final AdaptiveQualityAction action;
  final int? targetIndex;
  final int? originalIndex;
}

/// Conservative weak-network quality stepping policy (explicitly opt-in; default off).
class AdaptiveQualityDowngradePolicy {
  static const Duration rebufferWindow = Duration(seconds: 30);
  static const Duration minRebufferDuration = Duration(seconds: 2);
  static const int rebufferTriggerCount = 2;
  static const double downgradeCacheThresholdSec = 1.5;
  static const Duration downgradeCooldown = Duration(minutes: 10);
  static const Duration upgradeStableDuration = Duration(minutes: 3);
  static const double upgradeCacheThresholdSec = 4.0;

  int? _originalQualityIndex;
  DateTime? _lastDowngradeAt;
  DateTime? _stableSince;
  final List<DateTime> _longRebuffers = <DateTime>[];
  final List<(DateTime, double)> _cacheSamples = <(DateTime, double)>[];

  int? get originalQualityIndex => _originalQualityIndex;

  void recordRebuffer(Duration duration, DateTime now) {
    if (duration <= Duration.zero) return;
    _stableSince = null;
    if (duration <= minRebufferDuration) return;
    _pruneRebuffers(now);
    _longRebuffers.add(now);
  }

  void recordCacheSample(
    double? cacheSeconds,
    DateTime now, {
    bool buffering = false,
  }) {
    _pruneCacheSamples(now);
    if (cacheSeconds != null && cacheSeconds.isFinite && cacheSeconds >= 0) {
      _cacheSamples.add((now, cacheSeconds));
    }
    if (!buffering &&
        cacheSeconds != null &&
        cacheSeconds > upgradeCacheThresholdSec) {
      _stableSince ??= now;
    } else {
      _stableSince = null;
    }
  }

  AdaptiveQualityDecision evaluate({
    required bool enabled,
    required int currentIndex,
    required List<bool> availableQualities,
    required DateTime now,
  }) {
    if (!enabled ||
        currentIndex < 0 ||
        currentIndex >= availableQualities.length) {
      return const AdaptiveQualityDecision.none();
    }

    _pruneRebuffers(now);
    _pruneCacheSamples(now);

    final cooldownPassed = _lastDowngradeAt == null ||
        now.difference(_lastDowngradeAt!) >= downgradeCooldown;
    if (cooldownPassed &&
        _longRebuffers.length >= rebufferTriggerCount &&
        _cacheSamples.isNotEmpty) {
      final sum = _cacheSamples.fold<double>(0.0, (acc, e) => acc + e.$2);
      final avgCache = sum / _cacheSamples.length;
      if (avgCache < downgradeCacheThresholdSec) {
        for (var i = currentIndex + 1; i < availableQualities.length; i++) {
          if (availableQualities[i]) {
            _originalQualityIndex ??= currentIndex;
            _lastDowngradeAt = now;
            _longRebuffers.clear();
            _stableSince = null;
            return AdaptiveQualityDecision.downgrade(
              targetIndex: i,
              originalIndex: _originalQualityIndex,
            );
          }
        }
      }
    }

    final original = _originalQualityIndex;
    final stableSince = _stableSince;
    if (original != null &&
        currentIndex > original &&
        stableSince != null &&
        now.difference(stableSince) >= upgradeStableDuration) {
      for (var i = currentIndex - 1; i >= original; i--) {
        if (availableQualities[i]) {
          _stableSince = null;
          if (i == original) {
            _originalQualityIndex = null;
          }
          return AdaptiveQualityDecision.upgrade(
            targetIndex: i,
            originalIndex: original,
          );
        }
      }
    }

    return const AdaptiveQualityDecision.none();
  }

  void _pruneRebuffers(DateTime now) {
    final cutoff = now.subtract(rebufferWindow);
    _longRebuffers.removeWhere((t) => t.isBefore(cutoff));
  }

  void _pruneCacheSamples(DateTime now) {
    final cutoff = now.subtract(rebufferWindow);
    _cacheSamples.removeWhere((e) => e.$1.isBefore(cutoff));
  }

  void reset() {
    _originalQualityIndex = null;
    _lastDowngradeAt = null;
    _stableSince = null;
    _longRebuffers.clear();
    _cacheSamples.clear();
  }
}
