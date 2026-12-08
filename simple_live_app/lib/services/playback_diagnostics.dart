import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

class PlaybackSnapshot {
  final double? sourceFps, outputFps, cacheSeconds;
  final int? voDrops, decoderDrops;
  final String hardwareDecoder;
  final Duration elapsed;
  final bool hasDropCounters;
  // The current mpv embedding has no presentation-frame counter. Never use
  // estimated-vf-fps or display Hz as a substitute for measured rendering FPS.
  double? get renderFps => null;
  const PlaybackSnapshot({
    this.sourceFps,
    this.outputFps,
    this.cacheSeconds,
    this.voDrops,
    this.decoderDrops,
    this.hardwareDecoder = '',
    this.elapsed = Duration.zero,
    this.hasDropCounters = true,
  });
}

/// Six read-only mpv queries/second, never per-frame Dart callbacks.
class PlaybackDiagnostics with WidgetsBindingObserver {
  final Future<String> Function(String) read;
  final double? Function()? readPassiveCacheSeconds;
  final bool passiveOnlyByDefault;
  final Duration? passiveDropProbeInterval;
  final void Function(PlaybackSnapshot)? onSample;
  final DateTime Function()? _now;
  final DateTime? _startedAt;

  PlaybackDiagnostics({
    required this.read,
    this.readPassiveCacheSeconds,
    this.passiveOnlyByDefault = false,
    this.passiveDropProbeInterval,
    this.onSample,
    DateTime Function()? now,
  })  : _now = now,
        _startedAt = now?.call();

  final snapshot = const PlaybackSnapshot().obs;
  final _clock = Stopwatch()..start();
  Timer? _timer;
  bool _closed = false,
      _busy = false,
      _playing = false,
      _foreground = true,
      _observing = false,
      _detailedSampling = false;
  int _generation = 0;
  Duration? _lastPassiveDropProbeElapsed;

  Duration get _currentElapsed =>
      _now != null ? _now!.call().difference(_startedAt!) : _clock.elapsed;

  void setDetailedSampling(bool enabled) {
    if (_closed || _detailedSampling == enabled) return;
    _detailedSampling = enabled;
    ++_generation;
    if (enabled && _playing && _foreground) {
      unawaited(sample());
    }
  }

  void setPlaying(bool playing) {
    if (_closed) return;
    _playing = playing;
    ++_generation;
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (_closed || !_playing || !_foreground) return;
    unawaited(sample());
    _timer =
        Timer.periodic(const Duration(seconds: 1), (_) => unawaited(sample()));
  }

  Future<String> _readSafe(
    String key, {
    Duration timeout = const Duration(seconds: 1),
  }) async {
    try {
      return await read(key).timeout(timeout);
    } on Exception {
      return '';
    } on AssertionError {
      // The player may have been destroyed while a sample was pending.
      return '';
    }
  }

  double? _parseNumber(String raw, {bool positive = false}) {
    final n = double.tryParse(raw);
    return n != null && n.isFinite && (positive ? n > 0 : n >= 0) ? n : null;
  }

  Future<void> sample() async {
    if (_closed || _busy || !_foreground) return;
    _busy = true;
    final generation = _generation;
    try {
      final elapsed = _currentElapsed;
      if (passiveOnlyByDefault && !_detailedSampling) {
        final probeInterval = passiveDropProbeInterval;
        final lastProbe = _lastPassiveDropProbeElapsed;
        final shouldProbeDrops = probeInterval != null &&
            (lastProbe == null || elapsed - lastProbe >= probeInterval);
        if (!shouldProbeDrops) {
          final value = PlaybackSnapshot(
            elapsed: elapsed,
            cacheSeconds: readPassiveCacheSeconds?.call(),
            hasDropCounters: false,
          );
          if (_closed || !_foreground || generation != _generation) return;
          snapshot.value = value;
          onSample?.call(value);
          return;
        }
        _lastPassiveDropProbeElapsed = elapsed;
        final values = await Future.wait([
          'container-fps',
          'frame-drop-count',
          'decoder-frame-drop-count',
          'hwdec-current',
        ].map((key) =>
            _readSafe(key, timeout: const Duration(milliseconds: 500))));
        if (_closed || !_foreground || generation != _generation) return;
        final value = PlaybackSnapshot(
          elapsed: elapsed,
          sourceFps: _parseNumber(values[0], positive: true),
          voDrops: _parseNumber(values[1])?.toInt(),
          decoderDrops: _parseNumber(values[2])?.toInt(),
          hardwareDecoder: values[3],
          cacheSeconds: readPassiveCacheSeconds?.call(),
        );
        snapshot.value = value;
        onSample?.call(value);
        return;
      }

      final values = await Future.wait([
        'container-fps',
        'estimated-vf-fps',
        'frame-drop-count',
        'decoder-frame-drop-count',
        'hwdec-current',
        'demuxer-cache-duration',
      ].map(_readSafe));
      if (_closed || !_foreground || generation != _generation) return;
      final value = PlaybackSnapshot(
        elapsed: elapsed,
        sourceFps: _parseNumber(values[0], positive: true),
        outputFps: _parseNumber(values[1], positive: true),
        voDrops: _parseNumber(values[2])?.toInt(),
        decoderDrops: _parseNumber(values[3])?.toInt(),
        hardwareDecoder: values[4],
        cacheSeconds: _parseNumber(values[5]),
      );
      snapshot.value = value;
      onSample?.call(value);
    } finally {
      _busy = false;
    }
  }

  void reset() {
    ++_generation;
    _lastPassiveDropProbeElapsed = null;
    snapshot.value = const PlaybackSnapshot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closed || state == AppLifecycleState.inactive) return;
    _foreground = state == AppLifecycleState.resumed;
    ++_generation;
    _schedule();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    ++_generation;
    _timer?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
  }
}

/// Conservative overload signal: three five-second windows each lose >10%.
/// Unknown counters, buffering, seeks and stream changes cannot trigger it.
class PlaybackDropGuard {
  Duration? _at;
  int? _vo, _decoder;
  int _badWindows = 0;
  void reset() {
    _at = null;
    _vo = _decoder = null;
    _badWindows = 0;
  }

  bool add(PlaybackSnapshot sample, Duration now, {bool buffering = false}) {
    final vo = sample.voDrops, decoder = sample.decoderDrops;
    final fps = sample.sourceFps;
    if (buffering || vo == null || decoder == null || fps == null || fps <= 0) {
      reset();
      return false;
    }
    if (_at == null || vo < _vo! || decoder < _decoder!) {
      _at = now;
      _vo = vo;
      _decoder = decoder;
      _badWindows = 0;
      return false;
    }
    final seconds = (now - _at!).inMicroseconds / 1000000;
    if (seconds < 5) return false;
    final drops = vo - _vo! + decoder - _decoder!;
    _at = now;
    _vo = vo;
    _decoder = decoder;
    _badWindows = drops > fps * seconds * 0.10 ? _badWindows + 1 : 0;
    return _badWindows >= 3;
  }
}
