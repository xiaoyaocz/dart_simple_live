import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

enum DeviceTier {
  low,
  mid,
  high;

  String get label => switch (this) {
        DeviceTier.low => '流畅档（低配）',
        DeviceTier.mid => '均衡档（中配）',
        DeviceTier.high => '极致档（旗舰）',
      };
}

/// Probes mobile hardware tier conservatively once at startup and lets
/// mobile performance mode override (`0=自动, 1=流畅, 2=均衡, 3=极致`) apply.
class DeviceCapability {
  DeviceCapability({
    DeviceInfoPlugin? deviceInfo,
  }) : _deviceInfo = deviceInfo;

  static final DeviceCapability instance = DeviceCapability();

  final DeviceInfoPlugin? _deviceInfo;
  DeviceTier _tier = DeviceTier.mid;
  int _cpuCores = Platform.numberOfProcessors;
  double? _totalRamGb;
  int? _androidSdkInt;
  Future<DeviceTier>? _probeFuture;

  DeviceTier get tier => _tier;
  int get cpuCores => _cpuCores;
  double? get totalRamGb => _totalRamGb;
  int? get androidSdkInt => _androidSdkInt;

  /// Parses `MemTotal` from `/proc/meminfo` in GiB.
  static double? parseMemTotalGb(String memInfo) {
    final match = RegExp(r'MemTotal:\s+(\d+)\s+kB').firstMatch(memInfo);
    if (match == null) return null;
    final kb = int.tryParse(match.group(1)!);
    if (kb == null || kb <= 0) return null;
    return kb / (1024 * 1024);
  }

  /// Pure classification rule (conservative, preferring lower tier on gaps):
  /// - `low`: RAM <= 4.5GB (4GB nominal), or <= 6 CPU cores, or Android API <= 29
  /// - `high`: RAM >= 10.5GB (12GB nominal), >= 8 CPU cores, and Android API >= 31
  /// - `mid`: everything in between
  static DeviceTier classify({
    required int cpuCores,
    required double? totalRamGb,
    int? androidSdkInt,
  }) {
    if ((totalRamGb != null && totalRamGb <= 4.5) ||
        cpuCores <= 6 ||
        (androidSdkInt != null && androidSdkInt <= 29)) {
      return DeviceTier.low;
    }
    if (totalRamGb != null &&
        totalRamGb >= 10.5 &&
        cpuCores >= 8 &&
        (androidSdkInt == null || androidSdkInt >= 31)) {
      return DeviceTier.high;
    }
    return DeviceTier.mid;
  }

  Future<DeviceTier> probe() => _probeFuture ??= _runProbe();

  Future<DeviceTier> _runProbe() async {
    _cpuCores = Platform.numberOfProcessors;
    if (Platform.environment.containsKey('FLUTTER_TEST') ||
        !Platform.isAndroid) {
      if (!Platform.isAndroid && !Platform.isIOS) {
        _tier = DeviceTier.high;
      }
      return _tier;
    }

    try {
      final memFile = File('/proc/meminfo');
      if (await memFile.exists()) {
        final text = await memFile.readAsString().timeout(
              const Duration(milliseconds: 500),
            );
        _totalRamGb = parseMemTotalGb(text);
      }
    } catch (_) {}

    try {
      final info = await (_deviceInfo ?? DeviceInfoPlugin())
          .androidInfo
          .timeout(const Duration(seconds: 1));
      _androidSdkInt = info.version.sdkInt;
    } catch (_) {}

    _tier = classify(
      cpuCores: _cpuCores,
      totalRamGb: _totalRamGb,
      androidSdkInt: _androidSdkInt,
    );
    return _tier;
  }

  /// Resolves effective tier from `performanceMode` (`0=自动, 1=流畅, 2=均衡, 3=极致`).
  DeviceTier effectiveTier({required int performanceMode}) {
    return switch (performanceMode) {
      1 => DeviceTier.low,
      2 => DeviceTier.mid,
      3 => DeviceTier.high,
      _ => _tier,
    };
  }

  bool allowSevereCatchup(DeviceTier resolved) => resolved != DeviceTier.low;

  double danmakuRateMultiplier(DeviceTier resolved) => switch (resolved) {
        DeviceTier.low => 0.6,
        DeviceTier.mid => 1.0,
        DeviceTier.high => 1.0,
      };

  int maxActiveDanmaku(DeviceTier resolved) => switch (resolved) {
        DeviceTier.low => 60,
        DeviceTier.mid => 120,
        DeviceTier.high => 160,
      };

  bool shouldCapInitialQuality(DeviceTier resolved) =>
      resolved == DeviceTier.low;

  bool allowHighFpsAutoSelection(DeviceTier resolved) =>
      resolved != DeviceTier.low;

  @visibleForTesting
  void setTierForTest(DeviceTier value) {
    _tier = value;
  }

  @visibleForTesting
  void resetForTest() {
    _tier = DeviceTier.mid;
    _totalRamGb = null;
    _androidSdkInt = null;
    _probeFuture = null;
  }
}
