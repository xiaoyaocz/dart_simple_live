import 'dart:math' as math;

enum PlayerPlatformKind {
  windows,
  android,
  ios,
  other;

  static PlayerPlatformKind fromFlags({
    required bool isWindows,
    required bool isAndroid,
    required bool isIos,
  }) {
    if (isWindows) return PlayerPlatformKind.windows;
    if (isAndroid) return PlayerPlatformKind.android;
    if (isIos) return PlayerPlatformKind.ios;
    return PlayerPlatformKind.other;
  }

  bool get isMobile =>
      this == PlayerPlatformKind.android || this == PlayerPlatformKind.ios;
}

enum NetworkClass {
  wifi,
  cellular,
  weak,
}

enum PlayerBufferPhase {
  firstFrame,
  startup,
  steady,
  adaptive,
}

/// Unified mpv playback configuration profile shared by single-room player and multi-view tiles.
class PlayerProfile {
  const PlayerProfile({
    required this.platform,
    required this.bufferMode,
    this.phase = PlayerBufferPhase.startup,
    this.networkClass = NetworkClass.wifi,
    this.isMultiView = false,
    this.isHls = false,
    int? bufferSizeMb,
    this.estimatedBitrateBytesPerSec = defaultEstimatedBitrateBytesPerSec,
  }) : _bufferSizeMbOverride = bufferSizeMb;

  /// Conservative 16 Mbps (~2 MB/s) estimate used to size demuxer read-ahead cache cleanly.
  static const int defaultEstimatedBitrateBytesPerSec = 2 * 1024 * 1024;
  static const int minDemuxerMaxBytes = 32 * 1024 * 1024;
  static const String defaultStreamLavfO =
      'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2';
  static const String baseDemuxerLavfO =
      'seg_max_retry=5,strict=experimental,allowed_extensions=ALL,'
      'protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto]';

  final PlayerPlatformKind platform;

  /// 0 = balanced (default), 1 = anti-jitter, 2 = low-latency
  final int bufferMode;
  final PlayerBufferPhase phase;
  final NetworkClass networkClass;
  final bool isMultiView;
  final bool isHls;
  final int? _bufferSizeMbOverride;
  final int estimatedBitrateBytesPerSec;

  int get bufferSizeMb {
    final override = _bufferSizeMbOverride;
    if (override != null) {
      return override.clamp(16, 256);
    }
    final base = platform == PlayerPlatformKind.windows ? 256 : 64;
    if (!isMultiView) return base;
    return (base ~/ 2).clamp(16, 128);
  }

  int get bufferSizeBytes => bufferSizeMb * 1024 * 1024;

  int get cacheSecs {
    if (isMultiView) {
      if (bufferMode == 2) return 10;
      return platform == PlayerPlatformKind.windows ? 20 : 15;
    }
    if (bufferMode == 1) return 30;
    if (bufferMode == 2) return 10;
    if (platform.isMobile) {
      return switch (networkClass) {
        NetworkClass.weak => 8,
        NetworkClass.cellular => 10,
        NetworkClass.wifi => platform == PlayerPlatformKind.android ? 15 : 20,
      };
    }
    return switch (platform) {
      PlayerPlatformKind.windows => 30,
      PlayerPlatformKind.android => 15,
      _ => 20,
    };
  }

  /// Never falls below 0.3s so unstable streams do not spin-underrun.
  String get cachePauseWait => switch (bufferMode) {
        1 => '2.5',
        2 => (platform == PlayerPlatformKind.windows ||
                platform == PlayerPlatformKind.android)
            ? '0.3'
            : '0.5',
        _ => switch (phase) {
            PlayerBufferPhase.firstFrame => '0.3',
            PlayerBufferPhase.adaptive => platform.isMobile ? '2' : '1.5',
            PlayerBufferPhase.startup => platform.isMobile ? '1.5' : '1.0',
            PlayerBufferPhase.steady => platform.isMobile
                ? switch (networkClass) {
                    NetworkClass.weak => '1.5',
                    NetworkClass.cellular => '1.2',
                    NetworkClass.wifi => '1.0',
                  }
                : '0.8',
          },
      };

  String get cachePauseInitial =>
      (bufferMode == 0 && phase == PlayerBufferPhase.firstFrame) ? 'no' : 'yes';

  int get demuxerMaxBytes {
    final maxBytes = bufferSizeBytes;
    final minFloor = (platform.isMobile && networkClass != NetworkClass.wifi)
        ? 16 * 1024 * 1024
        : minDemuxerMaxBytes;
    final floorBytes = math.min(minFloor, maxBytes);
    final rawTarget = estimatedBitrateBytesPerSec * cacheSecs;
    final target = (platform.isMobile && networkClass == NetworkClass.cellular)
        ? (rawTarget * 0.8).round()
        : rawTarget;
    return target.clamp(floorBytes, maxBytes);
  }

  static bool isHlsUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.path.isNotEmpty) {
      return uri.path.toLowerCase().endsWith('.m3u8');
    }
    return RegExp(r'\.m3u8($|\?)', caseSensitive: false).hasMatch(trimmed);
  }

  static String demuxerLavfO({
    required bool isHls,
    bool fastStart = false,
  }) {
    final parts = <String>[
      baseDemuxerLavfO,
      if (isHls) 'live_start_index=-2',
    ];
    return parts.join(',');
  }

  static String hlsDemuxerLavfO({required bool isHls}) =>
      demuxerLavfO(isHls: isHls);

  /// FFmpeg/libavformat default (5 MB). libmpv enforces probesize >= 32 and
  /// rejects '0', so non-firstFrame phases and pool resets must use this
  /// value instead of '0'.
  static const String defaultDemuxerLavfProbesize = '5000000';

  String get demuxerLavfProbesize =>
      phase == PlayerBufferPhase.firstFrame
          ? '524288'
          : defaultDemuxerLavfProbesize;

  String get demuxerLavfAnalyzeduration =>
      phase == PlayerBufferPhase.firstFrame ? '1.5' : '0';

  Map<String, String> toMpvProperties() => <String, String>{
        'ytdl': 'no',
        'cache-on-disk': 'no',
        'cache-secs': '$cacheSecs',
        'demuxer-max-bytes': '$demuxerMaxBytes',
        // Reclaim back-seek buffer wasted on live streams.
        'demuxer-max-back-bytes': '0',
        'cache-pause': 'yes',
        'cache-pause-wait': cachePauseWait,
        'cache-pause-initial': cachePauseInitial,
        'network-timeout': '10',
        'stream-lavf-o': defaultStreamLavfO,
        'demuxer-lavf-o': demuxerLavfO(
          isHls: isHls,
          fastStart: phase == PlayerBufferPhase.firstFrame,
        ),
        'demuxer-lavf-probesize': demuxerLavfProbesize,
        'demuxer-lavf-analyzeduration': demuxerLavfAnalyzeduration,
      };
}
