import 'dart:async';
import 'package:simple_live_app/services/desktop_window_mode.dart';
import 'dart:io';
import 'package:auto_orientation_v2/auto_orientation_v2.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:floating/floating.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/widgets/danmaku/canvas_danmaku.dart';
import 'package:volume_controller/volume_controller.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/custom_throttle.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/live_room/player/mobile_video_quality.dart';
import 'package:simple_live_app/modules/live_room/player/player_pool.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';
import 'package:simple_live_app/modules/live_room/player/windows_video_quality.dart';
import 'package:simple_live_app/services/native_refresh_controller.dart';
import 'package:simple_live_app/services/playback_diagnostics.dart';
import 'package:simple_live_app/services/startup_trace.dart';
import 'package:simple_live_app/services/windows_shader_assets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

mixin PlayerMixin {
  GlobalKey<VideoState> globalPlayerKey = GlobalKey<VideoState>();
  GlobalKey globalDanmuKey = GlobalKey();
  Future<void>? _playerInitialization;
  bool get hasInitializedPlayer => _playerInitialization != null;
  NativePlayer? tryNativePlatform() {
    try {
      final p = player.platform;
      return p is NativePlayer ? p : null;
    } catch (_) {
      return null;
    }
  }
  bool get isPlayerClosing => false;
  bool get isBackgroundForWakelock => false;
  bool get isAudioOnlyForWakelock => false;
  bool _wakelockHeld = false;
  bool get isWindowsPlayback => Platform.isWindows;
  @visibleForTesting
  bool get isAndroidPlayback => Platform.isAndroid;
  @visibleForTesting
  bool get isIosPlayback => Platform.isIOS;
  bool get isMobilePlayback => isAndroidPlayback || isIosPlayback;
  double get windowsDisplayHz => 0;
  Size? _windowsViewportSize;
  double _windowsViewportDpr = 1.0;
  ({int width, int height})? _appliedWindowsOutputSize;
  Timer? _windowsOutputResizeTimer;
  WindowsVideoProfileDecision? _appliedWindowsProfileDecision;
  bool _windowsQualityDegraded = false;
  int _windowsQualityDegradeCount = 0;
  bool _windowsQualityDegradeLocked = false;
  Timer? _windowsQualityRetryTimer;
  bool get isWindowsQualityDegraded => _windowsQualityDegraded;
  bool get isWindowsQualityDegradeLocked => _windowsQualityDegradeLocked;
  PlaybackDiagnostics? playbackDiagnostics;
  final startupTiming = ''.obs;
  void playbackSample(PlaybackSnapshot sample) {}

  PooledPlayerEntry? _ownedPoolEntry;
  VideoController? _fallbackVideoController;
  bool _reusedPooledPlayer = false;
  bool get usedPooledPlayer => _reusedPooledPlayer;
  NetworkClass get currentNetworkClass => NetworkClass.wifi;

  bool get _usePlayerPool =>
      isMobilePlayback && !Platform.environment.containsKey('FLUTTER_TEST');

  PooledPlayerEntry _ensureOwnedPlayer() {
    final existing = _ownedPoolEntry;
    if (existing != null) return existing;
    final settings = AppSettingsController.instance;
    final bufferMb = settings.playerBufferSize.value.clamp(16, 256);
    final logLevel =
        settings.logEnable.value ? MPVLogLevel.warn : MPVLogLevel.error;
    final configKey = PlayerPool.buildConfigKey(
      bufferSizeMb: bufferMb,
      logLevel: logLevel,
      custom: settings.customPlayerOutput.value,
      compatibility: settings.playerCompatMode.value,
      hardwareDecode: settings.hardwareDecode.value,
      videoOutput: settings.videoOutputDriver.value,
      hardwareDecoder: settings.videoHardwareDecoder.value,
      audioOutput: settings.customPlayerOutput.value
          ? settings.audioOutputDriver.value
          : (isWindowsPlayback ? settings.windowsAudioOutput.value : ''),
    );

    PooledPlayerEntry createEntry() {
      final createdPlayer = Player(
        configuration: PlayerConfiguration(
          title: "Simple Live Player",
          bufferSize: bufferMb * 1024 * 1024,
          logLevel: logLevel,
        ),
      );
      final createdController = VideoController(
        createdPlayer,
        configuration: settings.outputPolicy.videoConfiguration(
          custom: settings.customPlayerOutput.value,
          compatibility: settings.playerCompatMode.value,
          hardwareDecode: settings.hardwareDecode.value,
          videoOutput: settings.videoOutputDriver.value,
          hardwareDecoder: settings.videoHardwareDecoder.value,
        ),
      );
      return PooledPlayerEntry(
        player: createdPlayer,
        videoController: createdController,
        configKey: configKey,
      );
    }

    if (_usePlayerPool) {
      final acquired = PlayerPool.instance.acquire(
        configKey: configKey,
        create: createEntry,
      );
      _ownedPoolEntry = acquired.entry;
      _reusedPooledPlayer = acquired.reused;
      return acquired.entry;
    }
    final created = createEntry();
    _ownedPoolEntry = created;
    _reusedPooledPlayer = false;
    return created;
  }

  /// 播放器实例（移动端经 PlayerPool 复用最近闲置实例以缩短切房初始化耗时）
  Player get player => _ensureOwnedPlayer().player;

  /// 同一播放器只配置一次；失败时允许下次打开直播流重新尝试。
  Future<void> initializePlayer() async {
    final pending = _playerInitialization;
    if (pending != null) {
      await pending;
      return;
    }
    final initialization = _configurePlayer();
    _playerInitialization = initialization;
    try {
      await initialization;
    } catch (_) {
      if (identical(_playerInitialization, initialization)) {
        _playerInitialization = null;
      }
      rethrow;
    }
  }

  PlayerProfile buildPlayerProfile({
    PlayerBufferPhase phase = PlayerBufferPhase.startup,
    bool isHls = false,
    NetworkClass? networkClass,
  }) {
    final settings = AppSettingsController.instance;
    return PlayerProfile(
      platform: PlayerPlatformKind.fromFlags(
        isWindows: isWindowsPlayback,
        isAndroid: isAndroidPlayback,
        isIos: isIosPlayback,
      ),
      bufferMode: settings.playerBufferMode.value,
      phase: phase,
      networkClass: networkClass ?? currentNetworkClass,
      isHls: isHls,
      bufferSizeMb: settings.playerBufferSize.value,
    );
  }

  String playbackBufferWait({
    bool adaptive = false,
    PlayerBufferPhase? phase,
  }) =>
      buildPlayerProfile(
        phase: phase ??
            (adaptive ? PlayerBufferPhase.adaptive : PlayerBufferPhase.startup),
      ).cachePauseWait;

  ({int width, int height}) _safeSourceVideoDimensions() {
    try {
      return (
        width: player.state.width ?? 0,
        height: player.state.height ?? 0,
      );
    } catch (_) {
      return (width: 0, height: 0);
    }
  }

  Future<void> _applyWindowsSuperResolution(
    NativePlayer pp, {
    Future<String?>? shaderPath,
    bool force = false,
  }) async {
    if (!isWindowsPlayback || isPlayerClosing) return;
    final src = _safeSourceVideoDimensions();
    final out = _appliedWindowsOutputSize;
    final decision = WindowsVideoQuality.decideVideoProfile(
      sourceWidth: src.width,
      sourceHeight: src.height,
      outputWidth: out?.width ?? 0,
      outputHeight: out?.height ?? 0,
      superResolutionPreference:
          AppSettingsController.instance.windowsSuperResolution.value,
      dropDegraded: _windowsQualityDegraded,
    );
    if (!force && decision == _appliedWindowsProfileDecision) return;
    await WindowsVideoQuality.applyProfileDecision(
      pp,
      decision,
      shaderPath: shaderPath ??
          (decision.enableSuperResolution
              ? WindowsShaderAssets.resolveFsrcnnxPath()
              : null),
      isCancelled: () =>
          isPlayerClosing ||
          (decision.enableSuperResolution &&
              (!AppSettingsController.instance.windowsSuperResolution.value ||
                  _windowsQualityDegraded)),
    );
    if (!isPlayerClosing) {
      _appliedWindowsProfileDecision = decision;
    }
  }

  void _reapplyWindowsVideoProfile() {
    if (!isWindowsPlayback || isPlayerClosing || !hasInitializedPlayer) return;
    final platform = tryNativePlatform();
    if (platform == null) return;
    unawaited(_applyWindowsSuperResolution(platform).catchError((Object _) {}));
  }

  void triggerWindowsDropDegradation() {
    if (!isWindowsPlayback ||
        isPlayerClosing ||
        _windowsQualityDegraded ||
        _windowsQualityDegradeLocked ||
        !hasInitializedPlayer ||
        tryNativePlatform() == null) {
      return;
    }
    _windowsQualityDegraded = true;
    _windowsQualityDegradeCount += 1;
    _windowsQualityRetryTimer?.cancel();
    _windowsQualityRetryTimer = null;
    _reapplyWindowsVideoProfile();
    if (_windowsQualityDegradeCount >= 2) {
      _windowsQualityDegradeLocked = true;
      return;
    }
    _windowsQualityRetryTimer = Timer(const Duration(seconds: 30), () {
      _windowsQualityRetryTimer = null;
      if (isPlayerClosing || _windowsQualityDegradeLocked) return;
      _windowsQualityDegraded = false;
      _reapplyWindowsVideoProfile();
    });
  }

  void resetWindowsDropDegradation() {
    _windowsQualityRetryTimer?.cancel();
    _windowsQualityRetryTimer = null;
    _windowsQualityDegradeCount = 0;
    _windowsQualityDegradeLocked = false;
    if (!_windowsQualityDegraded) return;
    _windowsQualityDegraded = false;
    _reapplyWindowsVideoProfile();
  }

  void updateWindowsVideoViewport(Size size, double devicePixelRatio) {
    if (!isWindowsPlayback || isPlayerClosing) return;
    if (!size.width.isFinite ||
        !size.height.isFinite ||
        !devicePixelRatio.isFinite ||
        size.width <= 0 ||
        size.height <= 0 ||
        devicePixelRatio <= 0) {
      return;
    }
    if (_windowsViewportSize == size &&
        _windowsViewportDpr == devicePixelRatio &&
        _appliedWindowsOutputSize != null) {
      return;
    }
    _windowsViewportSize = size;
    _windowsViewportDpr = devicePixelRatio;
    final srcW = player.state.width;
    final srcH = player.state.height;
    if (srcW == null || srcH == null || srcW <= 0 || srcH <= 0) {
      return;
    }
    scheduleWindowsVideoOutputSync();
  }

  void scheduleWindowsVideoOutputSync({
    bool reset = false,
    Duration delay = const Duration(milliseconds: 250),
  }) {
    if (!isWindowsPlayback || isPlayerClosing) return;
    if (reset) {
      _appliedWindowsOutputSize = null;
    }
    _windowsOutputResizeTimer?.cancel();
    _windowsOutputResizeTimer = Timer(delay, _syncWindowsVideoOutputSize);
  }

  void cancelWindowsVideoOutputSync() {
    _windowsOutputResizeTimer?.cancel();
    _windowsOutputResizeTimer = null;
    _windowsQualityRetryTimer?.cancel();
    _windowsQualityRetryTimer = null;
  }

  void _syncWindowsVideoOutputSize() {
    _windowsOutputResizeTimer = null;
    if (!isWindowsPlayback || isPlayerClosing) return;
    final viewport = _windowsViewportSize;
    if (viewport == null) return;
    final srcW = player.state.width;
    final srcH = player.state.height;
    if (srcW == null || srcH == null || srcW <= 0 || srcH <= 0) return;
    final target = WindowsVideoQuality.computeOutputSize(
      viewportWidth: viewport.width,
      viewportHeight: viewport.height,
      devicePixelRatio: _windowsViewportDpr,
      sourceWidth: srcW,
      sourceHeight: srcH,
      scaleMode: AppSettingsController.instance.scaleMode.value,
    );
    if (target != null && target != _appliedWindowsOutputSize) {
      _appliedWindowsOutputSize = target;
      unawaited(
        videoController
            .setSize(width: target.width, height: target.height)
            .catchError((Object _) {}),
      );
    }
    _reapplyWindowsVideoProfile();
  }

  Future<void> _configurePlayer() async {
    var pp = player.platform as NativePlayer;
    final settings = AppSettingsController.instance;
    final poolEntry = _ownedPoolEntry;
    final alreadyConfigured = poolEntry?.configured ?? false;
    if (!alreadyConfigured) {
      if (isWindowsPlayback) {
        final shaderPath = settings.windowsSuperResolution.value
            ? WindowsShaderAssets.resolveFsrcnnxPath().catchError((Object error) {
                Log.d('超分资源预读失败：${error.runtimeType}');
                return null;
              })
            : null;
        await pp.setProperty('http-proxy', '');
        await WindowsVideoQuality.applyBaseProperties(pp);
        await _applyWindowsSuperResolution(pp, shaderPath: shaderPath);
        await pp.setProperty('interpolation', 'no');
        await pp.setProperty('video-sync', 'audio');
        // 保留音频变速防变调，配合稳态画质参数。
        await pp.setProperty('audio-pitch-correction', 'yes');
        await WindowsVideoQuality.applyAudioCoexistence(
          pp,
          enabled: settings.windowsAudioCoexistence.value,
        );
        if (!settings.customPlayerOutput.value &&
            settings.windowsAudioOutput.value == 'openal') {
          await pp.setProperty('ao', 'openal');
        }
      } else if (isMobilePlayback) {
        if (isAndroidPlayback) await pp.setProperty('http-proxy', '');
        await MobileVideoQuality.applyBaseProperties(
          pp,
          isAndroid: isAndroidPlayback,
        );
        await pp.setProperty('interpolation', 'no');
        await pp.setProperty('video-sync', 'audio');
        await pp.setProperty('audio-pitch-correction', 'yes');
      } else {
        // Keep source timestamps/frame count; physical display Hz is managed separately.
        await pp.setProperty('interpolation', 'no');
        await pp.setProperty('video-sync', 'audio');
        await pp.setProperty('audio-pitch-correction', 'yes');
        await pp.setProperty('audio-resample-cutoff', '0.96');
      }
      // 设置音频输出驱动
      if (settings.customPlayerOutput.value) {
        if (player.platform is NativePlayer) {
          await (player.platform as dynamic).setProperty(
            'ao',
            settings.outputPolicy
                .audioOutput(settings.audioOutputDriver.value),
          );
        }
      }
    }
    // 直播使用有上限的内存缓存。cache-secs 是预读上限，不是起播等待时间。
    final profile = buildPlayerProfile(phase: PlayerBufferPhase.startup);
    for (final entry in profile.toMpvProperties().entries) {
      await pp.setProperty(entry.key, entry.value);
    }
    if (poolEntry != null) {
      poolEntry.configured = true;
    }
    playbackDiagnostics ??= PlaybackDiagnostics(
      read: (key) => pp.getProperty(key, waitForInitialization: false),
      readPassiveCacheSeconds: () {
        final ahead = player.state.buffer - player.state.position;
        if (ahead <= Duration.zero) return null;
        return ahead.inMilliseconds / 1000.0;
      },
      passiveOnlyByDefault:
          isAndroidPlayback && !settings.preferNativeFrameRate.value,
      passiveDropProbeInterval:
          isAndroidPlayback ? const Duration(seconds: 5) : null,
      onSample: playbackSample,
    );
  }

  Future<void> setVideoTrackEnabled(bool enabled) async {
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('vid', enabled ? 'auto' : 'no');
      }
    } catch (e) {
      Log.d('切换视频轨道状态失败：$e');
    }
  }

  /// 根据播放、听播与前后台状态统一持有/释放屏幕常亮锁，避免后台或暂停状态空耗电量。
  Future<void> syncWakelock() async {
    final shouldHold = !isPlayerClosing &&
        !isBackgroundForWakelock &&
        !isAudioOnlyForWakelock &&
        player.state.playing;
    if (_wakelockHeld == shouldHold) return;
    _wakelockHeld = shouldHold;
    try {
      if (shouldHold) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }

  /// 视频控制器
  VideoController get videoController {
    final owned = _ownedPoolEntry;
    if (owned != null) return owned.videoController;
    return _fallbackVideoController ??= VideoController(
      player,
      configuration: AppSettingsController.instance.outputPolicy.videoConfiguration(
        custom: AppSettingsController.instance.customPlayerOutput.value,
        compatibility: AppSettingsController.instance.playerCompatMode.value,
        hardwareDecode: AppSettingsController.instance.hardwareDecode.value,
        videoOutput: AppSettingsController.instance.videoOutputDriver.value,
        hardwareDecoder: AppSettingsController.instance.videoHardwareDecoder.value,
      ),
    );
  }
}

mixin PlayerStateMixin on PlayerMixin {
  ///音量控制条计时器
  Timer? hidevolumeTimer;

  /// 是否进入桌面端小窗
  RxBool smallWindowState = false.obs;

  /// 是否处于纯音频听播模式
  RxBool audioOnlyMode = false.obs;

  @override
  bool get isAudioOnlyForWakelock => audioOnlyMode.value;

  /// 是否显示弹幕
  RxBool showDanmakuState = false.obs;

  /// 是否显示控制器
  RxBool showControlsState = false.obs;

  /// 是否显示设置窗口
  RxBool showSettingState = false.obs;

  /// 是否显示弹幕设置窗口
  RxBool showDanmakuSettingState = false.obs;

  /// 是否处于锁定控制器状态
  RxBool lockControlsState = false.obs;

  /// 是否处于全屏状态
  RxBool fullScreenState = false.obs;

  /// 全屏关注抽屉是否展开（复用播放器内浮层，避免重复压栈和冷重建）
  final RxBool followDrawerOpen = false.obs;

  void openFollowDrawer() => followDrawerOpen.value = true;

  void closeFollowDrawer() {
    if (followDrawerOpen.value) {
      followDrawerOpen.value = false;
    }
  }

  /// 显示手势Tip
  RxBool showGestureTip = false.obs;

  /// 手势Tip文本
  RxString gestureTipText = "".obs;

  /// 手势Tip进度条（0.0~1.0）；null 表示纯图标/文字提示
  final RxnDouble gestureTipProgress = RxnDouble();

  /// 手势Tip图标
  final Rxn<IconData> gestureTipIcon = Rxn<IconData>();

  /// 竖屏长按 2.0x 追帧加速激活状态
  final RxBool longPressBoostActive = false.obs;

  /// 竖屏全屏左下角半透明悬浮聊天开关
  final RxBool verticalFullscreenChatVisible = true.obs;

  void onLongPressBoostStopped() {}

  void triggerMobileHaptic({bool light = true}) {
    if (kIsWeb || (!isAndroidPlayback && !isIosPlayback)) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (light) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.mediumImpact();
    }
  }

  void showTimedGestureTip(
    String text, {
    IconData? icon,
    double? progress,
    Duration duration = const Duration(milliseconds: 1100),
  }) {
    hideSeekTipTimer?.cancel();
    gestureTipIcon.value = icon;
    gestureTipProgress.value = progress;
    gestureTipText.value = text;
    showGestureTip.value = true;
    hideSeekTipTimer = Timer(duration, () {
      showGestureTip.value = false;
      gestureTipProgress.value = null;
      gestureTipIcon.value = null;
    });
  }

  /// 显示提示底部Tip
  RxBool showBottomTip = false.obs;

  /// 提示底部Tip文本
  RxString bottomTipText = "".obs;

  /// 自动隐藏控制器计时器
  Timer? hideControlsTimer;

  /// 自动隐藏提示计时器
  Timer? hideSeekTipTimer;

  /// 是否为竖屏直播间
  var isVertical = false.obs;

  /// 当前这条流是否已有播放进度（不是 playing 请求标志，也不代表视频首帧）。
  /// 起播阶段的缓冲属于正常等待，不该提示“缓冲中”。
  var hasPlayed = false.obs;

  /// 视频首帧已渲染（或复用播放器恢复出画），用于淡出房间封面占位（`P2-2`）。
  final RxBool firstFrameRendered = false.obs;

  /// 抖音影子换线 150ms 平滑过渡标记（`P1-2`）。
  final RxBool routeSwitchFading = false.obs;

  Widget? danmakuView;

  var showQualites = false.obs;
  var showLines = false.obs;

  /// 隐藏控制器
  void hideControls() {
    showControlsState.value = false;
    hideControlsTimer?.cancel();
  }

  void setLockState() {
    lockControlsState.value = !lockControlsState.value;
    if (lockControlsState.value) {
      showControlsState.value = false;
    } else {
      showControlsState.value = true;
    }
    triggerMobileHaptic();
    showTimedGestureTip(
      lockControlsState.value ? '已锁定画面' : '已解锁画面',
      icon: lockControlsState.value
          ? Icons.lock_outline_rounded
          : Icons.lock_open_rounded,
    );
  }

  /// 显示控制器
  void showControls() {
    showControlsState.value = true;
    resetHideControlsTimer();
  }

  /// 开始隐藏控制器计时
  /// - 当点击控制器上时功能时需要重新计时
  void resetHideControlsTimer() {
    hideControlsTimer?.cancel();

    hideControlsTimer = Timer(
      const Duration(
        seconds: 5,
      ),
      hideControls,
    );
  }

  void updateScaleMode() {
    var boxFit = BoxFit.contain;
    double? aspectRatio;
    if (player.state.width != null && player.state.height != null) {
      aspectRatio = player.state.width! / player.state.height!;
    }

    if (AppSettingsController.instance.scaleMode.value == 0) {
      boxFit = BoxFit.contain;
    } else if (AppSettingsController.instance.scaleMode.value == 1) {
      boxFit = BoxFit.fill;
    } else if (AppSettingsController.instance.scaleMode.value == 2) {
      boxFit = BoxFit.cover;
    } else if (AppSettingsController.instance.scaleMode.value == 3) {
      boxFit = BoxFit.contain;
      aspectRatio = 16 / 9;
    } else if (AppSettingsController.instance.scaleMode.value == 4) {
      boxFit = BoxFit.contain;
      aspectRatio = 4 / 3;
    }
    globalPlayerKey.currentState?.update(
      aspectRatio: aspectRatio,
      fit: boxFit,
    );
    if (Platform.isWindows) {
      scheduleWindowsVideoOutputSync(reset: true, delay: Duration.zero);
    }
  }
}
mixin PlayerDanmakuMixin on PlayerStateMixin {
  /// 弹幕控制器
  DanmakuController? danmakuController;

  /// 正在执行画布重挂，防止 `resync()` 再次触发登记形成递归。
  bool _resyncingDanmaku = false;

  void initDanmakuController(DanmakuController e) {
    final replaced = !identical(danmakuController, e);
    danmakuController = e;
    // 画布换了一块（例如全屏与窗口布局各自重建了一次 Stack）：旧画布上的
    // 弹幕不会再被绘制，新画布需要立刻对齐一遍，否则房间会继续往死画布投递。
    if (replaced) {
      resyncDanmakuCanvas();
    }
    // danmakuController?.updateOption(
    //   DanmakuOption(
    //     fontSize: AppSettingsController.instance.danmuSize.value,
    //     area: AppSettingsController.instance.danmuArea.value,
    //     duration: AppSettingsController.instance.danmuSpeed.value,
    //     opacity: AppSettingsController.instance.danmuOpacity.value,
    //     strokeWidth: AppSettingsController.instance.danmuStrokeWidth.value,
    //     fontWeight: FontWeight
    //         .values[AppSettingsController.instance.danmuFontWeight.value],
    //   ),
    // );
  }

  /// 让当前弹幕画布重新对齐到房间。
  ///
  /// 全屏 / 退出全屏 / 恢复窗口后调用：重新登记控制器、回收按旧尺寸排好但
  /// 已经画不出来的残留弹幕，必要时重启绘制。幂等，重复调用无副作用。
  void resyncDanmakuCanvas() {
    final controller = danmakuController;
    if (controller == null || _resyncingDanmaku) return;
    _resyncingDanmaku = true;
    try {
      controller.resync();
    } finally {
      _resyncingDanmaku = false;
    }
  }

  /// 等当前帧布局完成（窗口尺寸已落定）后再对齐画布。
  void scheduleDanmakuResync() {
    if (danmakuController == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      resyncDanmakuCanvas();
    });
    // 窗口尺寸可能分几帧收敛，隔一拍再补一次；`resync` 幂等，多调不会重复订阅。
    Future.delayed(const Duration(milliseconds: 180), resyncDanmakuCanvas);
  }

  void updateDanmuOption(DanmakuOption? option) {
    if (danmakuController == null || option == null) return;
    danmakuController!.updateOption(option);
  }

  void disposeDanmakuController() {
    danmakuController?.clear();
  }

  Future<void> setAudioOnlyMode(bool enabled) async {
    if (audioOnlyMode.value == enabled) return;
    audioOnlyMode.value = enabled;
    if (enabled) {
      danmakuController?.clear();
    }
    await setVideoTrackEnabled(!enabled);
    unawaited(syncWakelock());
  }

  Future<void> toggleAudioOnlyMode() => setAudioOnlyMode(!audioOnlyMode.value);

  void addDanmaku(List<DanmakuContentItem> items) {
    if (!showDanmakuState.value) {
      return;
    }
    for (var item in items) {
      danmakuController?.addDanmaku(item);
    }
  }
}
mixin PlayerSystemMixin on PlayerMixin, PlayerStateMixin, PlayerDanmakuMixin {
  final DeviceInfoPlugin deviceInfo = DeviceInfoPlugin();
  bool _changingFullScreen = false;
  bool get isChangingFullScreen => _changingFullScreen;
  bool _restoringWindowSize = false;
  bool _playerClosing = false;

  @override
  bool get isPlayerClosing => _playerClosing;

  final pip = Floating();
  StreamSubscription<bool>? _pipSubscription;
  StreamSubscription<dynamic>? _orientationSubscription;
  Worker? _autoRotateWorker;
  bool _enteringPip = false;
  bool _insidePip = false;
  bool get isInsidePip => _insidePip;

  //final VolumeController volumeController = VolumeController();

  /// 初始化一些系统状态
  void initSystem() async {
    if (Platform.isAndroid || Platform.isIOS) {
      VolumeController.instance.showSystemUI = false;
    }
    initAutoRotateListener();

    // 屏幕常亮
    //WakelockPlus.enable();

    // 开始隐藏计时
    resetHideControlsTimer();

    // 进入全屏模式
    if (AppSettingsController.instance.autoFullScreen.value) {
      enterFullScreen();
    }
  }

  void initAutoRotateListener() {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    if (!Get.isRegistered<AppSettingsController>()) return;
    _autoRotateWorker?.dispose();
    _autoRotateWorker = ever<bool>(
      AppSettingsController.instance.autoRotateFullScreen,
      (_) => _syncAutoRotateSubscription(),
    );
    _syncAutoRotateSubscription();
  }

  void _syncAutoRotateSubscription() {
    unawaited(_orientationSubscription?.cancel());
    _orientationSubscription = null;
    if (_playerClosing || !Get.isRegistered<AppSettingsController>()) return;
    if (!AppSettingsController.instance.autoRotateFullScreen.value) return;
    _orientationSubscription = const EventChannel('simple_live/orientation')
        .receiveBroadcastStream()
        .listen((event) {
      if (_playerClosing ||
          _changingFullScreen ||
          isBackgroundForWakelock ||
          isInsidePip ||
          lockControlsState.value ||
          isVertical.value) {
        return;
      }
      final orientation = event?.toString() ?? '';
      if (orientation == 'landscapeLeft' || orientation == 'landscapeRight') {
        if (!fullScreenState.value) {
          unawaited(enterFullScreen());
        }
      } else if (orientation == 'portrait') {
        if (fullScreenState.value) {
          unawaited(exitFull());
        }
      }
    }, onError: (Object _) {});
  }

  void disposeAutoRotateListener() {
    _autoRotateWorker?.dispose();
    _autoRotateWorker = null;
    unawaited(_orientationSubscription?.cancel());
    _orientationSubscription = null;
  }

  /// 释放一些系统状态
  Future resetSystem() async {
    disposeAutoRotateListener();
    await _pipSubscription?.cancel();
    _pipSubscription = null;
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );

    await setPortraitOrientation();
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      // 亮度重置,桌面平台可能会报错,暂时不处理桌面平台的亮度
      try {
        await ScreenBrightness.instance.resetApplicationScreenBrightness();
      } catch (e) {
        Log.logPrint(e);
      }
    }

    _wakelockHeld = false;
    try {
      await WakelockPlus.disable();
    } catch (_) {}
  }

  /// 进入全屏
  Future<void> enterFullScreen() async {
    if (_restoringWindowSize) return;
    if (Platform.isWindows) {
      await _setWindowsFullScreen(true);
      return;
    }
    if (_playerClosing || _changingFullScreen || fullScreenState.value) return;
    _changingFullScreen = true;
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        //全屏
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: []);
        if (!isVertical.value) {
          //横屏
          await setLandscapeOrientation();
        }
      } else {
        if (_playerClosing) return;
        await windowManager.setFullScreen(true);
      }
      if (_playerClosing) {
        if (Platform.isAndroid || Platform.isIOS) {
          await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge,
              overlays: SystemUiOverlay.values);
          await setPortraitOrientation();
        } else {
          await windowManager.setFullScreen(false);
          await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        }
        return;
      }
      fullScreenState.value = true;
      triggerMobileHaptic();
    } finally {
      _changingFullScreen = false;
    }
    scheduleDanmakuResync();
    //danmakuController?.clear();
  }

  /// 退出全屏
  Future<void> exitFull() async {
    closeFollowDrawer();
    if (smallWindowState.value) {
      await exitSmallWindow();
      return;
    }
    if (Platform.isWindows) {
      await _setWindowsFullScreen(false);
      return;
    }
    if (_changingFullScreen || !fullScreenState.value) return;
    _changingFullScreen = true;
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge,
            overlays: SystemUiOverlay.values);
        await setPortraitOrientation();
      } else {
        await windowManager.setFullScreen(false);
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      }
      fullScreenState.value = false;
      lockControlsState.value = false;
      triggerMobileHaptic();
    } finally {
      _changingFullScreen = false;
    }
    scheduleDanmakuResync();

    //danmakuController?.clear();
  }

  /// Windows 查询、切换和状态同步共用一个锁，避免连续双击交叉执行。
  Future<void> _setWindowsFullScreen(bool? requested) async {
    if ((_playerClosing && requested != false) ||
        _changingFullScreen ||
        smallWindowState.value) {
      return;
    }
    _changingFullScreen = true;
    try {
      final current = await DesktopWindowMode.isFullScreen();
      if (_playerClosing && requested != false) return;
      final target = requested ?? !current;
      if (!target) closeFollowDrawer();
      // 在 resize 前准备布局；即使内部状态过期，也按实际窗口决定方向。
      fullScreenState.value = target;
      if (current != target) await DesktopWindowMode.setFullScreen(target);
      if (_playerClosing && target) await DesktopWindowMode.setFullScreen(false);
    } finally {
      try {
        fullScreenState.value = await DesktopWindowMode.isFullScreen();
        if (!fullScreenState.value) lockControlsState.value = false;
      } finally {
        _changingFullScreen = false;
      }
      // 全屏切换改变了视频区尺寸：让弹幕层重新挂回房间并清掉旧尺寸残留，
      // 否则窗口恢复后弹幕会停在退出前那一层不动。
      scheduleDanmakuResync();
    }
  }

  Size? _lastWindowSize;
  Offset? _lastWindowPosition;

  Future<void> restoreDefaultWindowSize() async {
    if (Platform.isAndroid ||
        Platform.isIOS ||
        _playerClosing ||
        _changingFullScreen ||
        _restoringWindowSize) {
      return;
    }
    _restoringWindowSize = true;
    try {
      // Restore native state before resizing: setSize alone cannot resize a
      // maximized/fullscreen window. Leave the user's window position intact.
      if (smallWindowState.value) await exitSmallWindow();
      await exitFull();
      if (_playerClosing) return;
      if (await windowManager.isMaximized()) await windowManager.unmaximize();
      if (_playerClosing) return;
      await windowManager.setSize(Constant.kDefaultWindowSize);
    } finally {
      _restoringWindowSize = false;
      // 从最大化 / 全屏恢复默认尺寸同样会改视频区宽高，弹幕层要跟着对齐。
      scheduleDanmakuResync();
    }
  }

  ///小窗模式()
  Future<void> enterSmallWindow() async {
    if (!(Platform.isAndroid || Platform.isIOS) &&
        !_changingFullScreen &&
        !fullScreenState.value) {
      _changingFullScreen = true;
      try {
        // 读取窗口大小
        _lastWindowSize = await windowManager.getSize();
        _lastWindowPosition = await windowManager.getPosition();

        if (Platform.isWindows) {
          await DesktopWindowMode.setCompact(true);
        } else {
          await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
        }
        // 获取视频窗口大小
        var width = player.state.width ?? 16;
        var height = player.state.height ?? 9;

        // 横屏还是竖屏
        if (height > width) {
          var aspectRatio = width / height;
          await windowManager.setSize(Size(400, 400 / aspectRatio));
        } else {
          var aspectRatio = height / width;
          await windowManager.setSize(Size(280 / aspectRatio, 280));
        }

        await windowManager.setAlwaysOnTop(true);
        smallWindowState.value = true;
        fullScreenState.value = true;
      } finally {
        _changingFullScreen = false;
      }
      scheduleDanmakuResync();
    }
  }

  ///退出小窗模式()
  Future<void> exitSmallWindow() async {
    if (!(Platform.isAndroid || Platform.isIOS) &&
        smallWindowState.value &&
        !_changingFullScreen) {
      _changingFullScreen = true;
      try {
        if (!Platform.isWindows) {
          await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        }
        if (_lastWindowSize != null) {
          await windowManager.setSize(_lastWindowSize!);
        }
        if (_lastWindowPosition != null) {
          await windowManager.setPosition(_lastWindowPosition!);
        }
        await windowManager.setAlwaysOnTop(false);
        if (Platform.isWindows) await DesktopWindowMode.setCompact(false);
        smallWindowState.value = false;
        fullScreenState.value = false;
        lockControlsState.value = false;
      } finally {
        _changingFullScreen = false;
      }
      scheduleDanmakuResync();
      //windowManager.setAlignment(Alignment.center);
    }
  }

  /// 设置横屏
  Future setLandscapeOrientation() async {
    if (await beforeIOS16()) {
      await AutoOrientation.landscapeAutoMode();
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  /// 设置竖屏
  Future setPortraitOrientation() async {
    if (await beforeIOS16()) {
      AutoOrientation.portraitAutoMode();
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  }

  /// 是否是IOS16以下
  Future<bool> beforeIOS16() async {
    if (Platform.isIOS) {
      var info = await deviceInfo.iosInfo;
      var version = info.systemVersion;
      var versionInt = int.tryParse(version.split('.').first) ?? 0;
      return versionInt < 16;
    } else {
      return false;
    }
  }

  Future saveScreenshot() async {
    try {
      SmartDialog.showLoading(msg: "正在保存截图");
      //检查相册权限,仅iOS需要
      var permission = await Utils.checkPhotoPermission();
      if (!permission) {
        SmartDialog.showToast("没有相册权限");
        SmartDialog.dismiss(status: SmartStatus.loading);
        return;
      }

      var imageData = await player.screenshot();
      if (imageData == null) {
        SmartDialog.showToast("截图失败,数据为空");
        SmartDialog.dismiss(status: SmartStatus.loading);
        return;
      }

      if (Platform.isIOS || Platform.isAndroid) {
        await ImageGallerySaverPlus.saveImage(
          imageData,
        );
        SmartDialog.showToast("已保存截图至相册");
      } else {
        //选择保存文件夹
        var path = await FilePicker.platform.saveFile(
          allowedExtensions: ["jpg"],
          type: FileType.image,
          fileName: "${DateTime.now().millisecondsSinceEpoch}.jpg",
        );
        if (path == null) {
          SmartDialog.showToast("取消保存");
          SmartDialog.dismiss(status: SmartStatus.loading);
          return;
        }
        var file = File(path);
        await file.writeAsBytes(imageData);
        SmartDialog.showToast("已保存截图至${file.path}");
      }
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("截图失败");
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
    }
  }

  Future<void> enablePIP() async {
    if (defaultTargetPlatform != TargetPlatform.android ||
        _playerClosing ||
        _enteringPip ||
        _insidePip) {
      return;
    }
    _enteringPip = true;
    try {
      if (!await pip.isPipAvailable) {
        if (!_playerClosing) SmartDialog.showToast("设备不支持小窗播放");
        return;
      }
      if (_playerClosing) return;
      final beforeDanmaku = showDanmakuState.value;
      final beforeControls = showControlsState.value;
      final width = player.state.width ?? 0;
      final height = player.state.height ?? 0;
      final ratio = height > width || (width == 0 && isVertical.value)
          ? const Rational.vertical()
          : const Rational.landscape();
      final status = await pip.enable(ImmediatePiP(aspectRatio: ratio));
      if (_playerClosing) return;
      if (status != PiPStatus.enabled) {
        SmartDialog.showToast("无法进入小窗播放");
        return;
      }
      _insidePip = true;
      if (AppSettingsController.instance.pipHideDanmu.value) {
        showDanmakuState.value = false;
      }
      danmakuController?.clear();
      showControlsState.value = false;

      void restore() {
        _insidePip = false;
        final subscription = _pipSubscription;
        _pipSubscription = null;
        unawaited(subscription?.cancel());
        if (_playerClosing) return;
        danmakuController?.clear();
        showDanmakuState.value = beforeDanmaku;
        showControlsState.value = beforeControls;
      }

      _pipSubscription = const EventChannel('simple_live/pip')
          .receiveBroadcastStream()
          .cast<bool>()
          .listen((inPip) {
        if (!inPip) restore();
      }, onError: (Object error) {
        Log.logPrint(error);
        restore();
      }, onDone: restore);
    } catch (e) {
      Log.logPrint(e);
      if (!_playerClosing) SmartDialog.showToast("无法进入小窗播放");
    } finally {
      _enteringPip = false;
    }
  }
}
mixin PlayerGestureControlMixin
    on PlayerStateMixin, PlayerMixin, PlayerSystemMixin {
  /// 单击显示/隐藏控制器
  void onTap() {
    if (showControlsState.value) {
      hideControls();
    } else {
      showControls();
      if (lockControlsState.value && fullScreenState.value) {
        showTimedGestureTip(
          '画面已锁定，点击锁图标解锁',
          icon: Icons.lock_outline_rounded,
        );
      }
    }
  }

  //桌面端操控
  void onEnter(PointerEnterEvent event) {
    if (!showControlsState.value) {
      showControls();
    }
  }

  void onExit(PointerExitEvent event) {
    if (showControlsState.value) {
      hideControls();
    }
  }

  void onHover(PointerHoverEvent event, BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final targetPosition = screenHeight * 0.25; // 计算屏幕顶部25%的位置
    if (event.position.dy <= targetPosition ||
        event.position.dy >= targetPosition * 3) {
      if (!showControlsState.value) {
        showControls();
      }
    }
  }

  /// 双击全屏/退出全屏
  Future<void> onDoubleTap() async {
    if (lockControlsState.value || _restoringWindowSize) {
      return;
    }
    if (Platform.isWindows && !smallWindowState.value) {
      await _setWindowsFullScreen(null);
      return;
    }
    if (fullScreenState.value) {
      await exitFull();
    } else {
      await enterFullScreen();
    }
  }

  bool verticalDragging = false;
  bool leftVerticalDrag = false;
  var _currentVolume = 0.0;
  var _currentBrightness = 1.0;
  var verStartPosition = 0.0;

  DelayedThrottle? throttle;
  bool _scaleGestureActive = false;
  bool _pinchHandled = false;
  Offset _scaleStartFocal = Offset.zero;
  String _scaleModeKind = '';

  /// 移动端单指滑动调节亮度/音量与双指捏合切换适应/铺满（统一使用 Scale 手势器）
  Future<void> onMobileScaleStart(ScaleStartDetails details) async {
    if (lockControlsState.value && fullScreenState.value) {
      return;
    }
    _scaleGestureActive = true;
    _pinchHandled = false;
    _scaleStartFocal = details.focalPoint;
    _scaleModeKind = details.pointerCount >= 2 ? 'pinch' : '';
    if (details.pointerCount >= 2) {
      return;
    }
    final dy = details.focalPoint.dy;
    if (dy < Get.height * 0.15 || dy > Get.height * 0.85) {
      _scaleGestureActive = false;
      return;
    }
    verStartPosition = dy;
    leftVerticalDrag = details.focalPoint.dx < Get.width / 2;
    throttle = DelayedThrottle(120);
    verticalDragging = true;
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        _currentVolume = await VolumeController.instance.getVolume();
      } catch (_) {}
      try {
        _currentBrightness = await ScreenBrightness.instance.application;
      } catch (_) {}
    }
  }

  void onMobileScaleUpdate(ScaleUpdateDetails details) {
    if (lockControlsState.value && fullScreenState.value) {
      return;
    }
    if (!_scaleGestureActive) return;
    if (!Platform.isAndroid && !Platform.isIOS) return;

    if (details.pointerCount >= 2 || _scaleModeKind == 'pinch') {
      _scaleModeKind = 'pinch';
      if (!_pinchHandled) {
        if (details.scale >= 1.18) {
          _pinchHandled = true;
          AppSettingsController.instance.setScaleMode(2);
          updateScaleMode();
          triggerMobileHaptic();
          showTimedGestureTip('画面：铺满', icon: Icons.fit_screen_rounded);
        } else if (details.scale <= 0.84) {
          _pinchHandled = true;
          AppSettingsController.instance.setScaleMode(0);
          updateScaleMode();
          triggerMobileHaptic();
          showTimedGestureTip(
            '画面：适应',
            icon: Icons.fullscreen_exit_rounded,
          );
        }
      }
      return;
    }

    if (!verticalDragging) return;
    if (_scaleModeKind.isEmpty) {
      final dx = (details.focalPoint.dx - _scaleStartFocal.dx).abs();
      final dy = (details.focalPoint.dy - _scaleStartFocal.dy).abs();
      if (dy < 8 || dy <= dx) return;
      _scaleModeKind = 'vertical';
    }
    if (_scaleModeKind != 'vertical') return;
    hideSeekTipTimer?.cancel();
    showGestureTip.value = true;
    if (leftVerticalDrag) {
      setGestureBrightness(details.focalPoint.dy);
    } else {
      setGestureVolume(details.focalPoint.dy);
    }
  }

  void onMobileScaleEnd(ScaleEndDetails details) {
    final wasVertical = _scaleModeKind == 'vertical';
    _scaleGestureActive = false;
    _pinchHandled = false;
    _scaleModeKind = '';
    throttle = null;
    verticalDragging = false;
    leftVerticalDrag = false;
    lastVolume = -1;
    if (wasVertical || gestureTipProgress.value != null) {
      showGestureTip.value = false;
      gestureTipProgress.value = null;
      gestureTipIcon.value = null;
    }
  }

  void onMobileLongPressStart(LongPressStartDetails details) {
    if (lockControlsState.value || audioOnlyMode.value || isPlayerClosing) {
      return;
    }
    longPressBoostActive.value = true;
    triggerMobileHaptic();
    hideSeekTipTimer?.cancel();
    gestureTipIcon.value = Icons.fast_forward_rounded;
    gestureTipProgress.value = null;
    gestureTipText.value = '2.0x 追帧加速中';
    showGestureTip.value = true;
    try {
      unawaited(player.setRate(2.0).catchError((Object _) {}));
    } catch (_) {}
  }

  void onMobileLongPressEnd(LongPressEndDetails details) {
    stopMobileLongPressBoost();
  }

  void stopMobileLongPressBoost() {
    if (!longPressBoostActive.value) return;
    longPressBoostActive.value = false;
    showGestureTip.value = false;
    gestureTipProgress.value = null;
    gestureTipIcon.value = null;
    try {
      unawaited(player.setRate(1.0).catchError((Object _) {}));
    } catch (_) {}
    onLongPressBoostStopped();
  }

  /// 竖向手势开始
  void onVerticalDragStart(DragStartDetails details) async {
    if (lockControlsState.value && fullScreenState.value) {
      return;
    }

    final dy = details.globalPosition.dy;
    // 开始位置必须是中间2/4的位置
    if (dy < Get.height * 0.25 || dy > Get.height * 0.75) {
      return;
    }

    verStartPosition = dy;
    leftVerticalDrag = details.globalPosition.dx < Get.width / 2;

    throttle = DelayedThrottle(200);

    verticalDragging = true;
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      showGestureTip.value = true;
    }
    if (Platform.isAndroid || Platform.isIOS) {
      _currentVolume = await VolumeController.instance.getVolume();
    }
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      _currentBrightness = await ScreenBrightness.instance.application;
    }
  }

  /// 竖向手势更新
  void onVerticalDragUpdate(DragUpdateDetails e) async {
    if (lockControlsState.value && fullScreenState.value) {
      return;
    }
    if (verticalDragging == false) return;
    if (!Platform.isAndroid && !Platform.isIOS) {
      return;
    }
    //String text = "";
    //double value = 0.0;

    Log.logPrint("$verStartPosition/${e.globalPosition.dy}");

    if (leftVerticalDrag) {
      setGestureBrightness(e.globalPosition.dy);
    } else {
      setGestureVolume(e.globalPosition.dy);
    }
  }

  int lastVolume = -1; // it's ok to be -1

  void setGestureVolume(double dy) {
    double value = 0.0;
    double seek;
    if (dy > verStartPosition) {
      value = ((dy - verStartPosition) / (Get.height * 0.5));

      seek = _currentVolume - value;
      if (seek < 0) {
        seek = 0;
      }
    } else {
      value = ((dy - verStartPosition) / (Get.height * 0.5));
      seek = value.abs() + _currentVolume;
      if (seek > 1) {
        seek = 1;
      }
    }
    int volume = _convertVolume((seek * 100).round());
    if (volume == lastVolume) {
      return;
    }
    lastVolume = volume;
    // update UI outside throttle to make it more fluent
    gestureTipIcon.value =
        volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded;
    gestureTipProgress.value = volume / 100.0;
    gestureTipText.value = "音量 $volume%";
    throttle?.invoke(() async => await _realSetVolume(volume));
  }

  // 0 to 100, 5 step each
  int _convertVolume(int volume) {
    return (volume / 5).round() * 5;
  }

  Future _realSetVolume(int volume) async {
    Log.logPrint(volume);
    VolumeController.instance.setVolume(volume / 100);
  }

  void setGestureBrightness(double dy) {
    final value = (dy - verStartPosition) / (Get.height * 0.5);
    final seek = (_currentBrightness - value).clamp(0.0, 1.0).toDouble();
    ScreenBrightness.instance.setApplicationScreenBrightness(seek);
    gestureTipIcon.value = Icons.brightness_6_rounded;
    gestureTipProgress.value = seek;
    gestureTipText.value = "亮度 ${(seek * 100).toInt()}%";
    Log.logPrint(value);
  }

  /// 竖向手势完成
  void onVerticalDragEnd(DragEndDetails details) async {
    if (lockControlsState.value && fullScreenState.value) {
      return;
    }
    throttle = null;
    verticalDragging = false;
    leftVerticalDrag = false;
    showGestureTip.value = false;
    gestureTipProgress.value = null;
    gestureTipIcon.value = null;
  }
}

class PlayerController extends BaseController
    with
        PlayerMixin,
        PlayerStateMixin,
        PlayerDanmakuMixin,
        PlayerSystemMixin,
        PlayerGestureControlMixin {
  @override
  void onInit() {
    initSystem();
    initStream();
    initNativeRefresh();
    //设置音量
    player.setVolume(AppSettingsController.instance.playerVolume.value);
    super.onInit();
  }

  StreamSubscription<String>? _errorSubscription;
  StreamSubscription? _completedSubscription;
  StreamSubscription? _widthSubscription;
  StreamSubscription? _heightSubscription;
  StreamSubscription? _logSubscription;
  StreamSubscription? _playingSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<bool>? _bufferingSubscription;
  bool _streamsInitialized = false;
  NativeRefreshController? _nativeRefresh;
  StreamSubscription<Tracks>? _sourceTracks;
  Worker? _superResWorker;
  Worker? _audioCoexistenceWorker;

  double get nativeDisplayHz => _nativeRefresh?.displayHz.value ?? 0;

  @override
  double get windowsDisplayHz => nativeDisplayHz;

  void initNativeRefresh() {
    if (_nativeRefresh != null || _playerClosing) return;
    final refresh = _nativeRefresh = NativeRefreshController();
    refresh.start();
    _sourceTracks = player.stream.tracks.listen((tracks) {
      final selected = player.state.track.video.id;
      final videos = tracks.video.where((v) => v.fps != null && v.fps! > 0).toList();
      if (videos.isEmpty) return;
      final track = videos.firstWhere((v) => v.id == selected, orElse: () => videos.first);
      unawaited(refresh.updateSource(track.fps!));
    });
  }

  void initStream() {
    if (_playerClosing || _streamsInitialized) return;
    _streamsInitialized = true;
    if (Get.isRegistered<AppSettingsController>()) {
      final settings = AppSettingsController.instance;
      if (isWindowsPlayback) {
        _superResWorker = ever<bool>(settings.windowsSuperResolution, (_) {
          if (!_playerClosing &&
              hasInitializedPlayer &&
              player.platform is NativePlayer) {
            unawaited((() async {
              try {
                await _applyWindowsSuperResolution(
                    player.platform as NativePlayer);
              } catch (_) {}
            })());
          }
        });
        _audioCoexistenceWorker = ever<bool>(
          settings.windowsAudioCoexistence,
          (_) {
            if (!_playerClosing &&
                hasInitializedPlayer &&
                player.platform is NativePlayer) {
              unawaited((() async {
                try {
                  await WindowsVideoQuality.applyAudioCoexistence(
                    player.platform as NativePlayer,
                    enabled: settings.windowsAudioCoexistence.value,
                  );
                } catch (_) {}
              })());
            }
          },
        );
      }
    }
    _bufferingSubscription = player.stream.buffering.listen(mediaBuffering);
    _errorSubscription = player.stream.error.listen((event) {
      Log.d("播放器错误：$event");
      // 跳过无音频输出的错误
      // Could not open/initialize audio device -> no sound.
      if (event.contains('no sound.')) {
        return;
      }
      //SmartDialog.showToast(event);
      mediaError(event);
    });

    _playingSubscription = player.stream.playing.listen((event) {
      playbackDiagnostics?.setPlaying(event);
      unawaited(syncWakelock());
      if (event) {
        Log.d("Playing");
      }
    });

    _positionSubscription = player.stream.position.listen((position) {
      mediaPosition(position);
    });

    _completedSubscription = player.stream.completed.listen((event) {
      if (event) {
        mediaEnd();
      }
    });
    _logSubscription = player.stream.log.listen((event) {
      if (!kReleaseMode || AppSettingsController.instance.logEnable.value) {
        Log.d("播放器日志：$event");
      }
    });
    _widthSubscription = player.stream.width.listen((event) {
      Log.d(
          'width:$event  W:${(player.state.width)}  H:${(player.state.height)}');
      isVertical.value =
          (player.state.height ?? 9) > (player.state.width ?? 16);
      if (Platform.isWindows) {
        scheduleWindowsVideoOutputSync(
          reset: true,
          delay: const Duration(milliseconds: 180),
        );
      }
    });
    _heightSubscription = player.stream.height.listen((event) {
      Log.d(
          'height:$event  W:${(player.state.width)}  H:${(player.state.height)}');
      isVertical.value =
          (player.state.height ?? 9) > (player.state.width ?? 16);
      if (Platform.isWindows) {
        scheduleWindowsVideoOutputSync(
          reset: true,
          delay: const Duration(milliseconds: 180),
        );
      }
    });
  }

  void disposeStream() {
    playbackDiagnostics?.dispose();
    _sourceTracks?.cancel();
    _superResWorker?.dispose();
    _superResWorker = null;
    _audioCoexistenceWorker?.dispose();
    _audioCoexistenceWorker = null;
    cancelWindowsVideoOutputSync();
    final refresh = _nativeRefresh;
    _nativeRefresh = null;
    if (refresh != null) unawaited(refresh.dispose());
    _streamsInitialized = false;
    _bufferingSubscription?.cancel();
    _errorSubscription?.cancel();
    _completedSubscription?.cancel();
    _widthSubscription?.cancel();
    _heightSubscription?.cancel();
    _logSubscription?.cancel();
    _pipSubscription?.cancel();
    disposeAutoRotateListener();
    _playingSubscription?.cancel();
    _positionSubscription?.cancel();
  }

  void mediaEnd() {
    unawaited(syncWakelock());
  }

  void mediaError(String error) {
    unawaited(syncWakelock());
  }

  void mediaBuffering(bool buffering) {}

  void mediaPosition(Duration position) {
    if (position > Duration.zero) hasPlayed.value = true;
  }

  void showDebugInfo() {
    final refresh = _nativeRefresh;
    playbackDiagnostics?.setDetailedSampling(true);
    Utils.showBottomSheet(
      title: "播放信息",
      child: ListView(
        children: [
          Obx(() => ListTile(
            title: const Text('开播阶段耗时'),
            subtitle: Text(startupTiming.value.isEmpty
                ? '等待播放进度，非首帧渲染计时' : startupTiming.value),
          )),
          Obx(() {
            StartupTraceRecorder.instance.revision.value;
            final recorder = StartupTraceRecorder.instance;
            final latest = recorder.latest;
            return ListTile(
              title: Text('启动诊断 Trace（已记录 ${recorder.records.length}/20）'),
              subtitle: Text(
                latest == null ? '暂无记录' : latest.formatSummary(),
              ),
              trailing: TextButton(
                onPressed: () {
                  Utils.copyToClipboard(recorder.exportJson());
                  SmartDialog.showToast('已复制启动诊断 JSON');
                },
                child: const Text('复制 JSON'),
              ),
            );
          }),
          if (refresh != null) Obx(() {
            return ListTile(
              title: const Text('原生帧率 / 屏幕刷新率'),
              subtitle: Text('直播源 ${refresh.sourceFps.value > 0 ? '${refresh.sourceFps.value.toStringAsFixed(2)} fps' : '读取中'} · '
                  '屏幕 ${refresh.displayHz.value > 0 ? '${refresh.displayHz.value.toStringAsFixed(2)} Hz' : '系统管理'} · '
                  '插帧关闭'),
            );
          }),
          if (playbackDiagnostics != null) Obx(() {
            final sample = playbackDiagnostics!.snapshot.value;
            String fps(double? v) => v == null ? '未提供' : '${v.toStringAsFixed(2)} fps';
            return ListTile(
              title: const Text('实时播放统计（每秒更新）'),
              subtitle: Text('源帧率（解复用器）：${fps(sample.sourceFps)}\n'
                '解码/滤镜输出估计：${fps(sample.outputFps)}\n'
                '渲染呈现帧率：当前后端未提供，不能用屏幕 Hz 代替\n'
                '输出丢帧：${sample.voDrops ?? '未提供'} · 解码丢帧：${sample.decoderDrops ?? '未提供'}\n'
                '当前硬解码：${sample.hardwareDecoder.isEmpty ? '未提供' : sample.hardwareDecoder}\n'
                '预读缓存：${sample.cacheSeconds?.toStringAsFixed(2) ?? '未提供'} 秒'),
            );
          }),
          ListTile(
            title: const Text("Resolution"),
            subtitle: Text('${player.state.width}x${player.state.height}'),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text:
                      "Resolution\n${player.state.width}x${player.state.height}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("VideoParams"),
            subtitle: Text(player.state.videoParams.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "VideoParams\n${player.state.videoParams}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("AudioParams"),
            subtitle: Text(player.state.audioParams.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "AudioParams\n${player.state.audioParams}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("Media"),
            subtitle: Text(player.state.playlist.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "Media\n${player.state.playlist}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("AudioTrack"),
            subtitle: Text(player.state.track.audio.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "AudioTrack\n${player.state.track.audio}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("VideoTrack"),
            subtitle: Text(player.state.track.video.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "VideoTrack\n${player.state.track.video}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("AudioBitrate"),
            subtitle: Text(player.state.audioBitrate.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "AudioBitrate\n${player.state.audioBitrate}",
                ),
              );
            },
          ),
          ListTile(
            title: const Text("Volume"),
            subtitle: Text(player.state.volume.toString()),
            onTap: () {
              Clipboard.setData(
                ClipboardData(
                  text: "Volume\n${player.state.volume}",
                ),
              );
            },
          ),
        ],
      ),
    ).whenComplete(() => playbackDiagnostics?.setDetailedSampling(false));
  }

  @override
  void onClose() async {
    Log.w("播放器关闭");
    closeFollowDrawer();
    stopMobileLongPressBoost();
    _playerClosing = true;
    hideControlsTimer?.cancel();
    hidevolumeTimer?.cancel();
    hideSeekTipTimer?.cancel();
    // 先解绑事件，避免等待窗口/系统恢复时迟到的错误触发恢复或唤醒锁。
    disposeStream();
    if (hasInitializedPlayer) {
      try {
        unawaited(player.stop().catchError((Object _) {}));
      } catch (_) {}
    }
    try {
      if (smallWindowState.value) {
        await exitSmallWindow();
      }
      if (fullScreenState.value) {
        await exitFull();
      }
      disposeDanmakuController();
      await resetSystem();
    } finally {
      // 窗口或系统插件恢复失败，也必须释放或归还原生解码与输出资源。
      try {
        final poolEntry = _ownedPoolEntry;
        _ownedPoolEntry = null;
        if (poolEntry != null) {
          await PlayerPool.instance.release(
            poolEntry,
            allowPool: _usePlayerPool,
          );
        } else {
          await player.dispose();
        }
      } finally {
        super.onClose();
      }
    }
  }
}
