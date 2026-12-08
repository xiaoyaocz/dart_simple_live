import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';

class PooledPlayerEntry {
  PooledPlayerEntry({
    required this.player,
    required this.videoController,
    required this.configKey,
    this.configured = false,
  });

  final Player player;
  final VideoController videoController;
  final String configKey;
  bool configured;
}

/// Single-slot warm player standby pool (`P1-6`) so mobile room exit -> enter
/// avoids tearing down and recreating libmpv every time, with deterministic reset
/// and memory-pressure eviction.
class PlayerPool {
  PlayerPool({
    Future<bool> Function(PooledPlayerEntry entry)? resetEntry,
    Future<void> Function(PooledPlayerEntry entry)? disposeEntry,
  })  : _resetEntry = resetEntry ?? _defaultResetEntry,
        _disposeEntry = disposeEntry ?? _defaultDisposeEntry;

  static final PlayerPool instance = PlayerPool();

  final Future<bool> Function(PooledPlayerEntry entry) _resetEntry;
  final Future<void> Function(PooledPlayerEntry entry) _disposeEntry;

  PooledPlayerEntry? _standby;
  int _clearEpoch = 0;
  int _totalCreated = 0;
  int _totalReused = 0;
  int _totalDisposed = 0;

  bool get hasStandby => _standby != null;
  int get totalCreated => _totalCreated;
  int get totalReused => _totalReused;
  int get totalDisposed => _totalDisposed;

  static String buildConfigKey({
    required int bufferSizeMb,
    required MPVLogLevel logLevel,
    required bool custom,
    required bool compatibility,
    required bool hardwareDecode,
    required String videoOutput,
    required String hardwareDecoder,
    String audioOutput = '',
  }) {
    return '$bufferSizeMb|${logLevel.name}|$custom|$compatibility|'
        '$hardwareDecode|$videoOutput|$hardwareDecoder|$audioOutput';
  }

  /// Returns a warm pooled instance if [configKey] matches, otherwise creates
  /// one synchronously and disposes any stale mismatched standby asynchronously.
  ({PooledPlayerEntry entry, bool reused}) acquire({
    required String configKey,
    required PooledPlayerEntry Function() create,
  }) {
    final standby = _standby;
    if (standby != null) {
      _standby = null;
      if (standby.configKey == configKey) {
        _totalReused++;
        return (entry: standby, reused: true);
      }
      _totalDisposed++;
      unawaited(_disposeEntry(standby).catchError((Object _) {}));
    }
    _totalCreated++;
    return (entry: create(), reused: false);
  }

  /// Resets playback state/tracks/rate and parks [entry] into the single standby
  /// slot when [allowPool] is true and no other standby is currently held.
  Future<void> release(
    PooledPlayerEntry entry, {
    bool allowPool = true,
  }) async {
    if (!allowPool || _standby != null) {
      _totalDisposed++;
      await _disposeEntry(entry).catchError((Object _) {});
      return;
    }

    final epoch = _clearEpoch;
    final clean = await _resetEntry(entry);
    if (!clean || _standby != null || epoch != _clearEpoch) {
      _totalDisposed++;
      await _disposeEntry(entry).catchError((Object _) {});
      return;
    }
    _standby = entry;
  }

  /// Disposes any pooled standby instance (e.g. on system memory pressure).
  Future<void> clear() async {
    _clearEpoch++;
    final standby = _standby;
    _standby = null;
    if (standby != null) {
      _totalDisposed++;
      await _disposeEntry(standby).catchError((Object _) {});
    }
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    await clear();
    _totalCreated = 0;
    _totalReused = 0;
    _totalDisposed = 0;
  }

  @visibleForTesting
  static Future<bool> defaultResetEntryForTest(PooledPlayerEntry entry) =>
      _defaultResetEntry(entry);

  static Future<bool> _defaultResetEntry(PooledPlayerEntry entry) async {
    try {
      await entry.player.stop().timeout(const Duration(seconds: 2));
      await entry.player.setRate(1.0).timeout(const Duration(seconds: 1));
      final platform = entry.player.platform;
      if (platform is NativePlayer) {
        for (final pair in const <(String, String)>[
          ('vid', 'auto'),
          ('aid', 'auto'),
          ('mute', 'no'),
          ('pause', 'no'),
          ('http-header-fields', ''),
          ('demuxer-lavf-o', PlayerProfile.baseDemuxerLavfO),
          ('demuxer-lavf-probesize', PlayerProfile.defaultDemuxerLavfProbesize),
          ('demuxer-lavf-analyzeduration', '0'),
          ('cache-pause-initial', 'yes'),
          ('cache-pause-wait', '1.5'),
        ]) {
          await platform
              .setProperty(pair.$1, pair.$2)
              .timeout(const Duration(seconds: 1));
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _defaultDisposeEntry(PooledPlayerEntry entry) async {
    try {
      await entry.player.dispose();
    } catch (_) {}
  }
}
