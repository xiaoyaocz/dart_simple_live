import 'dart:async';
import 'dart:io';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:simple_live_tv_app/app/controller/base_controller.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 播放器通用超时与重试参数配置（所有播放内核共用）
class PlayerPlaybackConfig {
  const PlayerPlaybackConfig._();

  /// 打开流 / 初始化超时时间
  static const Duration openTimeout = Duration(seconds: 6);

  /// 连续无进展判定为解码卡顿/黑屏并自动降级画质的阈值（秒）
  static const int stallThresholdSeconds = 5;

  /// 单次播放错误/结束后的重试等待时间
  static const Duration retryDelay = Duration(seconds: 1);
}

mixin PlayerMixin {
  GlobalKey<VideoState> globalPlayerKey = GlobalKey<VideoState>();
  GlobalKey globalDanmuKey = GlobalKey();

  /// 播放器实例
  late final player = Player(
    configuration: const PlayerConfiguration(
      title: "Simple Live Player",
      // bufferSize:
      //     // media-kit #549
      //     AppSettingsController.instance.playerBufferSize.value * 1024 * 1024,
    ),
  );

  /// 初始化播放器并设置 ao 参数
  Future<void> initializePlayer() async {
    var pp = player.platform as NativePlayer;

    // media_kit 仓库更新导致的问题，临时解决办法
    if (Platform.isAndroid) {
      await pp.setProperty('force-seekable', 'yes');
    }
  }

  /// 视频控制器
  late final videoController = VideoController(
    player,
    configuration: AppSettingsController.instance.playerCompatMode.value
        ? const VideoControllerConfiguration(
            vo: 'mediacodec_embed',
            hwdec: 'mediacodec',
          )
        : VideoControllerConfiguration(
            enableHardwareAcceleration:
                AppSettingsController.instance.hardwareDecode.value,
            androidAttachSurfaceAfterVideoParameters: false,
          ),
  );
}
mixin PlayerStateMixin on PlayerMixin {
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

  /// 显示手势Tip
  RxBool showGestureTip = false.obs;

  /// 手势Tip文本
  RxString gestureTipText = "".obs;

  /// 显示提示底部Tip
  RxBool showBottomTip = false.obs;

  /// 提示底部Tip文本
  RxString bottomTipText = "".obs;

  /// 自动隐藏控制器计时器
  Timer? hideControlsTimer;

  /// 自动隐藏提示计时器
  Timer? hideSeekTipTimer;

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
  }
}
mixin PlayerDanmakuMixin on PlayerStateMixin {
  /// 弹幕控制器
  DanmakuController? danmakuController;

  void initDanmakuController(DanmakuController e) {
    danmakuController = e;
    // danmakuController?.updateOption(
    //   DanmakuOption(
    //     fontSize: AppSettingsController.instance.danmuSize.value.w,
    //     area: AppSettingsController.instance.danmuArea.value,
    //     duration: AppSettingsController.instance.danmuSpeed.value,
    //     opacity: AppSettingsController.instance.danmuOpacity.value,
    //     strokeWidth: AppSettingsController.instance.danmuStrokeWidth.value.w,
    //   ),
    // );
  }

  void updateDanmuOption(DanmakuOption? option) {
    if (danmakuController == null || option == null) return;
    danmakuController!.updateOption(option);
  }

  void disposeDanmakuController() {
    danmakuController?.clear();
  }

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

  /// 初始化一些系统状态
  void initSystem() async {
    // 屏幕常亮
    WakelockPlus.enable();

    // 开始隐藏计时
    resetHideControlsTimer();
  }

  /// 释放一些系统状态
  Future resetSystem() async {
    await WakelockPlus.disable();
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
}

class PlayerController extends BaseController
    with PlayerMixin, PlayerStateMixin, PlayerDanmakuMixin, PlayerSystemMixin {
  @override
  void onInit() {
    initSystem();
    initStream();
    super.onInit();
  }

  var width = 0.obs;
  var height = 0.obs;

  StreamSubscription<String>? _errorSubscription;
  StreamSubscription? _completedSubscription;
  StreamSubscription? _widthSubscription;
  StreamSubscription? _heightSubscription;
  StreamSubscription? _logSubscription;

  void initStream() {
    _errorSubscription = player.stream.error.listen((event) {
      Log.d("播放器错误：$event");
      if (event.contains('no sound.')) {
        return;
      }
      //SmartDialog.showToast(event);
      mediaError(event);
    });

    _completedSubscription = player.stream.completed.listen((event) {
      if (event) {
        mediaEnd();
      }
    });
    _logSubscription = player.stream.log.listen((event) {
      Log.d("播放器日志：$event");
    });
    _widthSubscription = player.stream.width.listen((event) {
      Log.w(
          'width:$event  W:${(player.state.width)}  H:${(player.state.height)}');
      width.value = event ?? 0;
      // isVertical.value =
      //     (player.state.height ?? 9) > (player.state.width ?? 16);
    });
    _heightSubscription = player.stream.height.listen((event) {
      Log.w(
          'height:$event  W:${(player.state.width)}  H:${(player.state.height)}');
      height.value = event ?? 0;
      // isVertical.value =
      //     (player.state.height ?? 9) > (player.state.width ?? 16);
    });
  }

  void disposeStream() {
    _errorSubscription?.cancel();
    _completedSubscription?.cancel();
    _widthSubscription?.cancel();
    _heightSubscription?.cancel();
    _logSubscription?.cancel();
  }

  /// 原生 Media3 ExoPlayer 通道，仅在启用 ExoPlayer 且流为 HLS 时使用
  static const MethodChannel _exoMethodChannel =
      MethodChannel('simple_live_tv/exo_player');
  static const EventChannel _exoEventChannel =
      EventChannel('simple_live_tv/exo_player_events');

  final RxBool usingExoPlayer = false.obs;
  final RxBool exoFirstFrameRendered = false.obs;
  final RxBool exoIsPlaying = false.obs;
  final RxBool exoIsBuffering = false.obs;
  final RxInt exoRenderedFrames = 0.obs;
  final RxInt exoDroppedFrames = 0.obs;
  final RxInt exoWidth = 0.obs;
  final RxInt exoHeight = 0.obs;
  final RxDouble exoSourceFps = 0.0.obs;

  StreamSubscription? _exoEventSub;
  bool _exoPlaybackNotified = false;
  bool _exoErrorNotified = false;

  void _ensureExoEventListener() {
    _exoEventSub ??= _exoEventChannel.receiveBroadcastStream().listen((event) {
      if (!usingExoPlayer.value || event is! Map) return;
      final type = event['type']?.toString();
      if (type == 'error') {
        if (_exoErrorNotified) return;
        _exoErrorNotified = true;
        final msg = event['message']?.toString() ?? 'ExoPlayer playback error';
        Log.d("ExoPlayer错误：$msg");
        mediaError(msg);
        return;
      }
      if (type == 'log') {
        Log.d("ExoPlayer: ${event['message']}");
        return;
      }
      if (type == 'state') {
        final playing = event['isPlaying'] == true;
        final buffering = event['isBuffering'] == true;
        final firstFrame = event['firstFrameRendered'] == true;
        final rendered = (event['renderedFrames'] as num?)?.toInt() ?? 0;
        final dropped = (event['droppedFrames'] as num?)?.toInt() ?? 0;
        final w = (event['width'] as num?)?.toInt() ?? 0;
        final h = (event['height'] as num?)?.toInt() ?? 0;
        final fps = (event['fps'] as num?)?.toDouble() ?? 0.0;

        exoIsPlaying.value = playing;
        exoIsBuffering.value = buffering;
        exoFirstFrameRendered.value = firstFrame;
        exoRenderedFrames.value = rendered;
        exoDroppedFrames.value = dropped;
        if (fps > 0) {
          exoSourceFps.value = fps;
        }
        if (w > 0 && h > 0) {
          exoWidth.value = w;
          exoHeight.value = h;
          width.value = w;
          height.value = h;
        }
        if (playing && firstFrame && !_exoPlaybackNotified) {
          _exoPlaybackNotified = true;
          onPlaybackStarted();
        }
        onBufferingChanged(buffering);
      }
    }, onError: (e) {
      Log.d("ExoPlayer事件流异常：$e");
    });
  }

  Future<void> disposeExoPlayer({bool release = false}) async {
    usingExoPlayer.value = false;
    exoFirstFrameRendered.value = false;
    exoIsPlaying.value = false;
    exoIsBuffering.value = false;
    exoRenderedFrames.value = 0;
    exoDroppedFrames.value = 0;
    _exoPlaybackNotified = false;
    _exoErrorNotified = false;
    if (release) {
      await _exoEventSub?.cancel();
      _exoEventSub = null;
    }
    try {
      await _exoMethodChannel.invokeMethod(release ? 'dispose' : 'stop');
    } catch (_) {}
  }

  Future<void> openExoPlayer(String url, Map<String, String>? headers) async {
    _ensureExoEventListener();
    exoFirstFrameRendered.value = false;
    exoIsPlaying.value = false;
    exoIsBuffering.value = true;
    exoRenderedFrames.value = 0;
    exoDroppedFrames.value = 0;
    exoWidth.value = 0;
    exoHeight.value = 0;
    exoSourceFps.value = 0.0;
    _exoPlaybackNotified = false;
    _exoErrorNotified = false;
    usingExoPlayer.value = true;
    await _exoMethodChannel.invokeMethod('open', {
      'url': url,
      'headers': headers ?? const <String, String>{},
    });
  }

  void onPlaybackStarted() {}

  void onBufferingChanged(bool buffering) {}

  void mediaEnd() {}

  void mediaError(String error) {}

  @override
  void onClose() async {
    Log.w("播放器关闭");
    disposeStream();
    disposeDanmakuController();
    await disposeExoPlayer(release: true);
    await resetSystem();
    await player.dispose();
    super.onClose();
  }
}
