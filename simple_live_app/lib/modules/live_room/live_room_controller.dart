import 'dart:async';
import 'dart:math' as math;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:simple_live_app/modules/search/search_room_url.dart';
import 'package:simple_live_app/modules/search/search_controller.dart';
import 'package:simple_live_app/services/room_emoticons.dart';
import 'package:simple_live_app/services/self_danmaku_identity.dart';
import 'package:simple_live_app/services/search_danmaku_credentials.dart';
import 'package:simple_live_app/services/danmaku_throttle.dart';
import 'package:simple_live_app/services/adaptive_quality_downgrade_policy.dart';
import 'package:simple_live_app/services/device_capability.dart';
import 'package:simple_live_app/services/live_catchup_controller.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/playback_diagnostics.dart';
import 'package:simple_live_app/services/room_startup_cache.dart';
import 'package:simple_live_app/services/playback_route_history.dart';
import 'package:simple_live_app/services/startup_trace.dart';
import 'package:simple_live_app/services/stream_route_prober.dart';
import 'package:simple_live_app/widgets/live_message_content.dart';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/widgets/danmaku/canvas_danmaku.dart';
import 'package:share_plus/share_plus.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/live_room/chat_message_widget_cache.dart';
import 'package:simple_live_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';
import 'package:simple_live_app/modules/live_room/player/volume_step.dart';
import 'package:simple_live_app/modules/settings/danmu_settings_page.dart';
import 'package:simple_live_app/services/danmaku_filter.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/modules/live_room/player/fullscreen_follow_panel.dart';
import 'package:simple_live_app/services/windows_share_service.dart';
import 'playback_session.dart';
import 'player/native_playback_events.dart';
import 'room_share_dialog.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class _RoomOffline implements Exception {
  const _RoomOffline();
}

class LiveRoomController extends PlayerController with WidgetsBindingObserver {
  static final Set<LiveRoomController> activeControllers =
      <LiveRoomController>{};
  final Site pSite;
  final String pRoomId;
  final String pInitialCover;
  late LiveDanmaku liveDanmaku;
  LiveRoomController({
    required this.pSite,
    required this.pRoomId,
    this.pInitialCover = '',
  }) {
    rxSite = pSite.obs;
    rxRoomId = pRoomId.obs;
    rxInitialCover = pInitialCover.obs;
    liveDanmaku = site.liveSite.getDanmaku();
    // 抖音应该默认是竖屏的
    if (site.id == "douyin") {
      isVertical.value = true;
    }
  }

  late Rx<Site> rxSite;
  Site get site => rxSite.value;
  late Rx<String> rxRoomId;
  String get roomId => rxRoomId.value;
  late Rx<String> rxInitialCover;

  Rx<LiveRoomDetail?> detail = Rx<LiveRoomDetail?>(null);
  String get displayCover => (detail.value?.cover ?? '').isNotEmpty
      ? detail.value!.cover
      : rxInitialCover.value;
  var online = 0.obs;
  var followed = false.obs;
  var liveStatus = false.obs;
  // Unlike the initial false liveStatus, this means the server confirmed offline.
  var roomOffline = false.obs;
  RxList<LiveSuperChatMessage> superChats = RxList<LiveSuperChatMessage>();

  /// 滚动控制
  final ScrollController scrollController = ScrollController();
  bool _chatScrollScheduled = false;

  /// 聊天信息
  RxList<LiveMessage> messages = RxList<LiveMessage>();
  final chatRenderRevision = 0.obs;
  final chatWidgetCache = ChatMessageWidgetCache();

  /// 清晰度数据
  RxList<LivePlayQuality> qualites = RxList<LivePlayQuality>();

  /// 当前清晰度
  var currentQuality = -1;
  bool _nativeAutoSelection = false;
  final _nativeDropGuard = PlaybackDropGuard();
  final _windowsDropGuard = PlaybackDropGuard();
  final _mobileDropGuard = PlaybackDropGuard();
  bool _mobileDropDanmakuHalved = false;
  bool _mobileDropToastShown = false;
  @visibleForTesting
  bool get isMobileDropDanmakuHalved => _mobileDropDanmakuHalved;
  @visibleForTesting
  bool get hasShownMobileDropHint => _mobileDropToastShown;

  DeviceTier get _effectiveMobileTier => DeviceCapability.instance.effectiveTier(
        performanceMode: AppSettingsController.instance.performanceMode.value,
      );

  final _liveCatchup = LiveCatchupController();
  final _qualityDowngradePolicy = AdaptiveQualityDowngradePolicy();
  @visibleForTesting
  DateTime Function() qualityPolicyClock = DateTime.now;
  DateTime? _rebufferStartedAt;
  bool get canRestoreOriginalQuality {
    final original = _qualityDowngradePolicy.originalQualityIndex;
    return original != null &&
        original != currentQuality &&
        original >= 0 &&
        original < qualites.length &&
        qualites[original].isAvailable;
  }
  double _appliedPlaybackRate = 1.0;
  Duration? _liveLagBaseline;
  (Duration, Duration)? _previousLagSample;
  PlayerBufferPhase _bufferPhase = PlayerBufferPhase.startup;
  bool get _adaptiveBufferRaised => _bufferPhase == PlayerBufferPhase.adaptive;
  bool _observedVideoOutput = false;
  NetworkClass _networkClass = NetworkClass.wifi;
  @override
  NetworkClass get currentNetworkClass => _networkClass;
  StartupTraceSession? _traceSession;
  DateTime? _lastDouyinShadowSwitchAt;
  Timer? _routeSwitchFadeTimer;
  bool _isShadowLineSwitch = false;
  double? _lastSampledCacheSeconds;
  static const _backgroundPlaybackChannel =
      MethodChannel('simple_live/background_playback');
  bool _pendingForegroundRecovery = false;
  bool _isBackgroundAudioSession = false;
  bool _backgroundForegroundServiceStarted = false;
  Worker? _showDanmakuWorker;
  bool get _pauseBackgroundRecovery =>
      isBackground && !_isBackgroundAudioSession;

  Future<void> _startAndroidBackgroundPlaybackService() async {
    if (!Platform.isAndroid ||
        Platform.environment.containsKey('FLUTTER_TEST') ||
        _roomClosed ||
        _backgroundForegroundServiceStarted) {
      return;
    }
    try {
      await _backgroundPlaybackChannel.invokeMethod('start', {
        'title': detail.value?.title ?? '',
        'userName': detail.value?.userName ?? '',
      });
      _backgroundForegroundServiceStarted = true;
    } catch (e) {
      Log.d('启动后台播放服务失败：${e.runtimeType}');
    }
  }

  Future<void> _stopAndroidBackgroundPlaybackService() async {
    if (!Platform.isAndroid ||
        Platform.environment.containsKey('FLUTTER_TEST') ||
        !_backgroundForegroundServiceStarted) {
      return;
    }
    _backgroundForegroundServiceStarted = false;
    try {
      await _backgroundPlaybackChannel.invokeMethod('stop');
    } catch (e) {
      Log.d('停止后台播放服务失败：${e.runtimeType}');
    }
  }

  final _backoffRandom = math.Random();
  @visibleForTesting
  int Function()? recoveryBackoffJitterMs;
  @visibleForTesting
  bool get waitingForNetwork => _playback.waitingForNetwork;
  @visibleForTesting
  bool get recoveryRetryExhausted => _playback.retryExhausted;
  @visibleForTesting
  int get consecutiveRecoveryFailures => _playback.consecutiveRecoveryFailures;
  @visibleForTesting
  void handleNetworkTransitionForTest(NetworkTransition transition) =>
      _onNetworkTransition(transition);
  final _danmakuThrottle = DanmakuThrottle(dynamicRate: true);
  @visibleForTesting
  bool enableRouteProbe = !Platform.environment.containsKey('FLUTTER_TEST');
  @visibleForTesting
  late StreamRouteProber routeProber = StreamRouteProber(
    onRttSample: (rtt) {
      if (Get.isRegistered<NetworkStatusService>()) {
        NetworkStatusService.instance.recordProbeRtt(rtt);
        _syncNetworkClassFromService();
      }
    },
    onProbeError: () {
      if (Get.isRegistered<NetworkStatusService>()) {
        NetworkStatusService.instance.recordProbeFailure();
        _syncNetworkClassFromService();
      }
    },
  );
  List<NativeHlsVariant> _nativeVariants = [];
  double? _nativeFpsCeiling;

  void _syncDanmakuTierLimits() {
    if (isMobilePlayback) {
      final tier = _effectiveMobileTier;
      _danmakuThrottle.setTierLimits(
        rateMultiplier: DeviceCapability.instance.danmakuRateMultiplier(tier),
        maxActiveOnScreen: DeviceCapability.instance.maxActiveDanmaku(tier),
      );
    } else {
      _danmakuThrottle.setTierLimits(
        rateMultiplier: 1.0,
        maxActiveOnScreen: 120,
      );
    }
  }

  void _syncNetworkClassFromService() {
    if (Get.isRegistered<NetworkStatusService>()) {
      _networkClass = NetworkStatusService.instance.networkClass.value;
      _traceSession?.setEnvironment(networkClass: _networkClass.name);
    }
  }

  void _resetMobileDropState() {
    _mobileDropGuard.reset();
    _mobileDropDanmakuHalved = false;
    _mobileDropToastShown = false;
    _danmakuThrottle.setOverloadScale(1.0);
  }

  void _applyCatchupRate(double targetRate) {
    if (longPressBoostActive.value) return;
    if ((targetRate - _appliedPlaybackRate).abs() < 0.005) return;
    _appliedPlaybackRate = targetRate;
    try {
      unawaited(player.setRate(targetRate).catchError((Object e) {
        Log.d('更新追帧倍速失败：$e');
      }));
    } catch (e) {
      Log.d('更新追帧倍速失败：$e');
    }
  }

  @override
  void onLongPressBoostStopped() {
    _appliedPlaybackRate = 1.0;
  }

  void _resetCatchupRate() {
    _liveCatchup.reset();
    _applyCatchupRate(1.0);
  }

  @override
  void playbackSample(PlaybackSnapshot sample) {
    final settings = AppSettingsController.instance;
    _lastSampledCacheSeconds = sample.cacheSeconds;
    _traceSession?.setHardwareDecoder(sample.hardwareDecoder);
    final sampleActive = !_roomClosed &&
        !isBackground &&
        !roomOffline.value &&
        hasPlayed.value &&
        _playback.recovery == null &&
        player.state.playing;

    // 1. 直播累积延迟自动微倍速追帧（P2-4 收敛：cache > 4s、低端机禁用 1.15x）
    final position = player.state.position;
    final offset = sample.elapsed - position;
    final previous = _previousLagSample;
    if (!sampleActive || !liveStatus.value || audioOnlyMode.value) {
      _liveLagBaseline = null;
      _previousLagSample = null;
    } else {
      if (_liveLagBaseline == null || offset < _liveLagBaseline! ||
          (previous != null && (position < previous.$2 ||
              sample.elapsed - previous.$1 > const Duration(seconds: 25)))) {
        _liveLagBaseline = offset;
      }
      _previousLagSample = (sample.elapsed, position);
    }
    final baseline = _liveLagBaseline;
    final buffered = sample.cacheSeconds;
    final allowSevere = !isMobilePlayback ||
        DeviceCapability.instance.allowSevereCatchup(_effectiveMobileTier);
    final targetRate = _liveCatchup.evaluate(
      baseline != null && buffered != null && buffered > 4.0 &&
          previous != null && position > previous.$2
          ? (offset - baseline).inMilliseconds / 1000
          : null,
      enabled: settings.liveCatchupEnable.value,
      buffering: player.state.buffering,
      active: sampleActive && !audioOnlyMode.value,
      allowSevere: allowSevere,
    );
    _applyCatchupRate(targetRate);

    // 2. Windows 丢帧过载降档超分/去色带，30 秒后重试恢复
    if (isWindowsPlayback) {
      if (!sampleActive) {
        _windowsDropGuard.reset();
      } else if (!isWindowsQualityDegraded &&
          _windowsDropGuard.add(
            sample,
            sample.elapsed,
            buffering: player.state.buffering,
          )) {
        _windowsDropGuard.reset();
        triggerWindowsDropDegradation();
      }
    } else {
      _windowsDropGuard.reset();
    }

    // 2b. 移动端独立解码/输出掉帧保护（P1-1：先限流弹幕，再温和提示，不自动降画质）
    if (isMobilePlayback) {
      if (!sampleActive || audioOnlyMode.value || player.state.buffering) {
        _mobileDropGuard.reset();
      } else if (sample.hasDropCounters &&
          _mobileDropGuard.add(
            sample,
            sample.elapsed,
            buffering: player.state.buffering,
          )) {
        _mobileDropGuard.reset();
        final hwdec = sample.hardwareDecoder.trim().toLowerCase();
        if (hwdec == 'no') {
          if (!_mobileDropToastShown) {
            _mobileDropToastShown = true;
            if (!isBackground) {
              SmartDialog.showToast('当前画质超出设备解码能力，可切换流畅');
            }
          }
        } else if (!_mobileDropDanmakuHalved) {
          _mobileDropDanmakuHalved = true;
          _danmakuThrottle.setOverloadScale(0.5);
        } else if (!_mobileDropToastShown) {
          _mobileDropToastShown = true;
          if (!isBackground) {
            SmartDialog.showToast('当前画质超出设备解码能力，可切换流畅');
          }
        }
      }
    } else {
      _mobileDropGuard.reset();
    }

    // 3. 原生高帧率自动回退（保留原有帧率降档逻辑）
    if (_nativeAutoSelection && settings.preferNativeFrameRate.value) {
      if (!sampleActive) {
        _nativeDropGuard.reset();
      } else if (_nativeDropGuard.add(
        sample,
        sample.elapsed,
        buffering: player.state.buffering,
      )) {
        final fps = sample.sourceFps;
        if (fps != null) {
          final variant = chooseNativeHlsVariant(
            _nativeVariants,
            displayHz: nativeDisplayHz,
            maxFrameRate: fps - 1,
          );
          if (variant != null &&
              variant.frameRate >= 59 &&
              (playUrls.isEmpty ||
                  variant.uri.toString() != playUrls[currentLineIndex])) {
            // Reuse the already parsed manifest; do not probe the network on every sample.
            playUrls.value = _nativeVariants
                .where((v) => (v.frameRate - variant.frameRate).abs() < 0.01)
                .map((v) => v.uri.toString())
                .toSet()
                .toList();
            playUrls.remove(variant.uri.toString());
            playUrls.insert(0, variant.uri.toString());
            currentLineIndex = 0;
            _nativeFpsCeiling = variant.frameRate;
            _showPlayingQuality(variant);
            _nativeDropGuard.reset();
            if (!isBackground) {
              SmartDialog.showToast('网络波动，已切换至稳定帧率档位');
            }
            unawaited(setPlayer());
            return;
          }
        }
      }
    } else {
      _nativeDropGuard.reset();
    }

    // 4. 可选弱网自动降档与稳定后自动回升（默认关闭）
    if (sampleActive && !audioOnlyMode.value) {
      _qualityDowngradePolicy.recordCacheSample(
        sample.cacheSeconds,
        qualityPolicyClock(),
        buffering: player.state.buffering,
      );
      _evaluateAdaptiveQualityDowngrade();
    }
  }

  void _evaluateAdaptiveQualityDowngrade() {
    if (_roomClosed ||
        isBackground ||
        roomOffline.value ||
        _strictDouyinQuality ||
        qualites.length <= 1 ||
        currentQuality < 0 ||
        currentQuality >= qualites.length) {
      return;
    }
    final decision = _qualityDowngradePolicy.evaluate(
      enabled: AppSettingsController.instance.weakNetworkAutoDowngrade.value,
      currentIndex: currentQuality,
      availableQualities: qualites.map((q) => q.isAvailable).toList(),
      now: qualityPolicyClock(),
    );
    final targetIndex = decision.targetIndex;
    if (targetIndex == null) return;
    if (decision.action == AdaptiveQualityAction.downgrade) {
      _switchQualityAutomatically(targetIndex);
      addSysMsg(
        '弱网波动，已自动降至「${qualites[targetIndex].quality}」',
        data: const <String, String>{'action': 'restore_quality'},
      );
      chatRenderRevision.value++;
    } else if (decision.action == AdaptiveQualityAction.upgrade) {
      _switchQualityAutomatically(targetIndex);
      addSysMsg('网络已稳定，已自动恢复至「${qualites[targetIndex].quality}」');
      chatRenderRevision.value++;
    }
  }

  void _switchQualityAutomatically(int index) {
    if (index < 0 || index >= qualites.length || !qualites[index].isAvailable) {
      return;
    }
    _playback.waitingForNetwork = false;
    _playback.resetRecoveryBackoff();
    _nativeFpsCeiling = null;
    _nativeAutoSelection = false;
    _nativeDropGuard.reset();
    _windowsDropGuard.reset();
    _resetMobileDropState();
    currentQuality = index;
    getPlayUrl();
  }

  void restoreOriginalQuality() {
    final original = _qualityDowngradePolicy.originalQualityIndex;
    if (original == null ||
        original < 0 ||
        original >= qualites.length ||
        !qualites[original].isAvailable) {
      return;
    }
    if (original == currentQuality) {
      _qualityDowngradePolicy.reset();
      chatRenderRevision.value++;
      return;
    }
    final label = qualites[original].quality;
    selectManualQuality(original);
    SmartDialog.showToast('已恢复原画质「$label」');
  }

  var currentQualityInfo = "".obs;

  /// 线路数据
  RxList<String> playUrls = RxList<String>();

  Map<String, String>? playHeaders;

  /// 当前线路
  var currentLineIndex = -1;
  var currentLineInfo = "".obs;

  /// 退出倒计时
  var countdown = 60.obs;

  Timer? autoExitTimer;
  Timer? _autoExitFallbackTimer;

  /// 设置的自动关闭时间（分钟）
  var autoExitMinutes = 60.obs;

  ///是否延迟自动关闭
  var delayAutoExit = false.obs;

  /// 是否启用自动关闭
  var autoExitEnable = false.obs;

  /// 是否禁用自动滚动聊天栏
  /// - 当用户向上滚动聊天栏时，不再自动滚动
  var disableAutoScroll = false.obs;

  /// 是否处于后台
  var isBackground = false;

  /// 直播间加载失败
  var loadError = false.obs;
  Object? error;
  StackTrace? errorStackTrace;

  // 开播时长状态变量
  var liveDuration = "00:00:00".obs;
  Timer? _liveDurationTimer;
  final volumeScrollAnchorKey = GlobalKey();
  Timer? _volumeSliderTimer;
  bool _volumeSliderOpen = false;
  static const _volumeSliderTag = 'simple-live-volume-slider';
  int _roomRequest = 0;
  final _playback = PlaybackSession();
  NativePlaybackEvents? _nativePlaybackEvents;
  bool _roomClosed = false;
  bool similarGameRoomsOpen = false;
  Future<bool>? _offlineCheck;
  Future<int>? _qualityLevelFuture;
  Future<bool>? _cellularNetworkFuture;
  StreamSubscription<NetworkTransition>? _networkSubscription;
  bool _backgroundDanmakuPaused = false;
  final _openWatch = Stopwatch();
  final _openMarks = <String, int>{};
  final _lineWatch = Stopwatch();
  (String, String, String)? _openingRoute;
  String _requestedQuality = '';
  String? _actualQuality;
  String get _routeQuality => _actualQuality ??
      (currentQuality >= 0 && currentQuality < qualites.length
          ? qualites[currentQuality].quality
          : '');
  int _offlineCheckRequest = -1;
  bool _isCurrentRoomRequest(int request) =>
      !_roomClosed && request == _roomRequest;
  bool _isCurrentRequest(int request) =>
      !_roomClosed && request == _playback.generation;

  Future<T> _retryPlayRequest<T>(
      Future<T> Function() request, int generation) async {
    try {
      return await request();
    } catch (_) {
      if (!_isCurrentRequest(generation)) rethrow;
      if (await _confirmRoomOffline(generation)) throw const _RoomOffline();
      if (!_isCurrentRequest(generation)) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!_isCurrentRequest(generation)) rethrow;
      return request();
    }
  }

  Future<bool> _confirmRoomOffline(int request) {
    if (!_isCurrentRequest(request) || detail.value == null) {
      return Future.value(false);
    }
    if (roomOffline.value) return Future.value(true);
    if (_offlineCheckRequest == request && _offlineCheck != null) {
      return _offlineCheck!;
    }
    _offlineCheckRequest = request;
    final check = _readOfflineStatus(request);
    _offlineCheck = check;
    return check.whenComplete(() {
      if (identical(_offlineCheck, check)) _offlineCheck = null;
    });
  }

  Future<bool> _readOfflineStatus(int request) async {
    final source = site.liveSite;
    final id = roomId;
    try {
      // Status verification must not turn a transient failure into another long wait.
      final fresh = await source
          .getRoomDetail(roomId: id)
          .timeout(const Duration(seconds: 3));
      if (!_isCurrentRequest(request)) return false;
      if (fresh.status || fresh.isRecord) return false;
      _setRoomOffline(fresh);
      return true;
    } catch (e) {
      // A timeout, rate limit or transport error is NOT evidence of shutdown.
      Log.d('核验直播状态失败，保留原重试流程：${e.runtimeType}');
      return false;
    }
  }

  void _setRoomOffline(LiveRoomDetail room) {
    _lineWatch.stop();
    _nativePlaybackEvents?.reset();
    final request =
        _playback.advance(); // All old quality/URL/player results are stale.
    detail.value = room;
    roomOffline.value = true;
    liveStatus.value = false;
    online.value = 0;
    loadError.value = false;
    error = null;
    errorStackTrace = null;
    errorMsg.value = '';
    qualites.clear();
    playUrls.clear();
    playHeaders = null;
    currentQuality = -1;
    currentLineIndex = -1;
    currentQualityInfo.value = '';
    _requestedQuality = '';
    _actualQuality = null;
    currentLineInfo.value = '';
    _liveDurationTimer?.cancel();
    liveDuration.value = '00:00:00';
    _isBackgroundAudioSession = false;
    _pendingForegroundRecovery = false;
    unawaited(_stopAndroidBackgroundPlaybackService());
    _stopDanmaku();
    addSysMsg('主播已下播，已停止加载和自动重试');
    SmartDialog.dismiss(status: SmartStatus.loading);
    // Show offline immediately. A previous native open/stop may still be pending;
    // serialize cleanup behind it without holding the UI/loading dialog hostage.
    unawaited(_playback.enqueue(() async {
      if (!_isCurrentRequest(request) || !roomOffline.value) return;
      try {
        await player.stop();
      } catch (e) {
        Log.logPrint(e);
      }
    }));
  }

  @override
  void onInit() {
    activeControllers.add(this);
    WidgetsBinding.instance.addObserver(this);
    if (FollowService.instance.followList.isEmpty) {
      FollowService.instance.loadData();
    }
    initAutoExit();
    showDanmakuState.value = AppSettingsController.instance.danmuEnable.value;
    _showDanmakuWorker = ever<bool>(showDanmakuState, (enabled) {
      if (_roomClosed) return;
      if (!enabled) {
        danmakuController?.pause();
        danmakuController?.clear();
      } else if (!isBackground && !audioOnlyMode.value) {
        danmakuController?.resume();
      }
    });
    followed.value = DBService.instance.getFollowExist("${site.id}_$roomId");
    _loadSelfChatNickname();
    loadData(reusePrefetch: true);
    if (Get.isRegistered<NetworkStatusService>()) {
      _networkSubscription = NetworkStatusService.instance.transitions
          .listen(_onNetworkTransition);
    }

    scrollController.addListener(scrollListener);

    super.onInit();
  }

  void scrollListener() {
    if (scrollController.position.userScrollDirection ==
        ScrollDirection.forward) {
      disableAutoScroll.value = true;
    }
  }

  /// 初始化自动关闭倒计时
  void initAutoExit() {
    if (AppSettingsController.instance.autoExitEnable.value) {
      autoExitEnable.value = true;
      autoExitMinutes.value =
          AppSettingsController.instance.autoExitDuration.value;
      setAutoExit();
    } else {
      autoExitMinutes.value =
          AppSettingsController.instance.roomAutoExitDuration.value;
    }
  }

  void setAutoExit() {
    _autoExitFallbackTimer?.cancel();
    if (_roomClosed) return;
    if (!autoExitEnable.value) {
      autoExitTimer?.cancel();
      return;
    }
    autoExitTimer?.cancel();
    countdown.value = autoExitMinutes.value * 60;
    autoExitTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      countdown.value -= 1;
      if (countdown.value <= 0) {
        timer.cancel();
        _autoExitFallbackTimer = Timer(const Duration(seconds: 10), () async {
          if (_roomClosed || !autoExitEnable.value) return;
          await WakelockPlus.disable();
          if (_roomClosed || !autoExitEnable.value) return;
          exit(0);
        });
        autoExitTimer?.cancel();
        var delay = await Utils.showAlertDialog("定时关闭已到时,是否延迟关闭?",
            title: "延迟关闭", confirm: "延迟", cancel: "关闭", selectable: true);
        if (_roomClosed) return;
        _autoExitFallbackTimer?.cancel();
        _autoExitFallbackTimer = null;
        if (delay) {
          delayAutoExit.value = true;
          showAutoExitSheet();
          setAutoExit();
        } else {
          delayAutoExit.value = false;
          await WakelockPlus.disable();
          exit(0);
        }
      }
    });
  }
  // 弹窗逻辑

  void refreshRoom() {
    resetWindowsDropDegradation();
    //messages.clear();
    superChats.clear();
    loadData();
  }

  /// 聊天栏始终滚动到底部
  void chatScrollToBottom() {
    if (scrollController.hasClients) {
      // 如果手动上拉过，就不自动滚动到底部
      if (disableAutoScroll.value) {
        return;
      }
      final position = scrollController.position;
      if (position.pixels != position.maxScrollExtent) {
        scrollController.jumpTo(position.maxScrollExtent);
      }
    }
  }

  RoomEmoticons? _emoticons;
  RoomEmoticons? get roomEmoticons => _emoticons;
  int _pendingEmoticonDanmaku = 0;
  final List<LiveMessage> _queuedWsMessages = <LiveMessage>[];
  bool _wsBatchScheduled = false;
  List<LiveMessagePart> messageParts(LiveMessage message) =>
      _emoticons?.resolve(message) ?? message.parts;

  void _enqueueWSBatch(
    List<LiveMessage> batch,
    int request,
    LiveDanmaku source,
  ) {
    if (batch.isEmpty ||
        !_isCurrentRoomRequest(request) ||
        !identical(source, liveDanmaku) ||
        roomOffline.value) {
      return;
    }
    _queuedWsMessages.addAll(batch);
    if (_wsBatchScheduled) return;
    _wsBatchScheduled = true;
    scheduleMicrotask(() {
      _wsBatchScheduled = false;
      if (_queuedWsMessages.isEmpty) return;
      final drained = List<LiveMessage>.from(_queuedWsMessages);
      _queuedWsMessages.clear();
      if (_isCurrentRoomRequest(request) &&
          identical(source, liveDanmaku) &&
          !roomOffline.value) {
        onWSMessageBatch(drained);
      }
    });
  }

  /// 初始化弹幕接收事件
  void initDanmau() {
    _emoticons?.dispose();
    final resolver = RoomEmoticons(platform:site.id,roomId:roomId,
      args:detail.value?.danmakuData);
    _emoticons = resolver;
    resolver.addListener(() {
      if (!_roomClosed && identical(_emoticons, resolver)) {
        chatRenderRevision.value++;
        messages.refresh();
      }
    });
    unawaited(resolver.load());
    final request = _roomRequest;
    final source = liveDanmaku;
    bool current() => _isCurrentRoomRequest(request) &&
        identical(source, liveDanmaku) && !roomOffline.value;
    source.onMessage = (message) { if (current()) onWSMessage(message); };
    source.onMessageBatch = (batch) {
      if (current()) _enqueueWSBatch(batch, request, source);
    };
    source.onClose = (message) { if (current()) onWSClose(message); };
    source.onReady = () { if (current()) onWSReady(); };
  }

  void _stopDanmaku() {
    _queuedWsMessages.clear();
    _wsBatchScheduled = false;
    // Detach first: socket.close may emit callbacks after the next room starts.
    liveDanmaku.onMessage = null;
    liveDanmaku.onMessageBatch = null;
    liveDanmaku.onClose = null;
    liveDanmaku.onReady = null;
    unawaited(liveDanmaku.stop().catchError((Object error) {
      Log.d('关闭弹幕连接失败：${error.runtimeType}');
    }));
  }

  void _safeStartDanmaku(dynamic args) {
    unawaited(
      Future.sync(() => liveDanmaku.start(args)).catchError((Object e) {
        Log.d('连接弹幕失败：$e');
      }),
    );
  }

  Future<void> _startDanmakuForDetail(
      LiveRoomDetail roomDetail, int request) async {
    try {
      final danmakuData = await site.liveSite.resolveDanmakuData(roomDetail);
      if (!_isCurrentRoomRequest(request) ||
          _roomClosed ||
          roomOffline.value ||
          _backgroundDanmakuPaused ||
          _playback.waitingForNetwork) {
        return;
      }
      if (detail.value != null &&
          detail.value!.roomId == roomDetail.roomId &&
          danmakuData != null &&
          detail.value!.danmakuData == null) {
        detail.value = detail.value!.copyWith(danmakuData: danmakuData);
      }
      initDanmau();
      _safeStartDanmaku(danmakuData ?? roomDetail.danmakuData);
    } catch (e) {
      Log.d('连接弹幕失败：$e');
    }
  }

  void _reconnectDanmaku() {
    final currentDetail = detail.value;
    if (_roomClosed || roomOffline.value || currentDetail == null) return;
    _stopDanmaku();
    liveDanmaku = site.liveSite.getDanmaku();
    if (currentDetail.danmakuData == null) {
      unawaited(_startDanmakuForDetail(currentDetail, _roomRequest));
      return;
    }
    initDanmau();
    _safeStartDanmaku(currentDetail.danmakuData);
  }

  void _onNetworkTransition(NetworkTransition transition) {
    if (_roomClosed || roomOffline.value) return;
    if (transition == NetworkTransition.lost) {
      if (!_playback.waitingForNetwork) {
        _playback.waitingForNetwork = true;
        _playback.cancelWatchdogs();
        _stopDanmaku();
        // Keep last rendered video frame visible; inform user in chat.
        addSysMsg('网络已断开');
      }
      return;
    }
    if (transition == NetworkTransition.reconnected) {
      _syncNetworkClassFromService();
      final wasWaiting =
          _playback.waitingForNetwork || _playback.retryExhausted;
      _playback.waitingForNetwork = false;
      _playback.resetRecoveryBackoff();
      mediaErrorRetryCount = 0;
      _cellularNetworkFuture = null;
      PlaybackRouteHistory.instance.clearFailuresForSite(site.id);
      if (_pauseBackgroundRecovery) {
        if (wasWaiting) _pendingForegroundRecovery = true;
        return;
      }
      final stalledOrErrored = wasWaiting ||
          loadError.value ||
          error != null ||
          (!player.state.playing && !player.state.completed) ||
          player.state.buffering;
      if (stalledOrErrored) {
        if (detail.value == null) {
          loadData(reusePrefetch: false);
        } else if (playUrls.isEmpty) {
          getPlayQualites(_playback.generation);
        } else {
          _playback.failureTimer?.cancel();
          _playback.failureTimer = null;
          _recoverPlayback(error: '网络已恢复', immediate: true);
        }
        if (!isBackground) {
          SmartDialog.showToast('网络已恢复，正在重连直播');
        }
      }
      if (liveStatus.value && !_backgroundDanmakuPaused) {
        _reconnectDanmaku();
      }
      return;
    }
    if (transition == NetworkTransition.switchedToCellular ||
        transition == NetworkTransition.switchedToWifi) {
      _cellularNetworkFuture = null;
      if (Get.isRegistered<NetworkStatusService>()) {
        _networkClass = NetworkStatusService.instance.networkClass.value;
      } else {
        _networkClass = transition == NetworkTransition.switchedToCellular
            ? NetworkClass.cellular
            : NetworkClass.wifi;
      }
      _traceSession?.setEnvironment(networkClass: _networkClass.name);
      if (isMobilePlayback && _bufferPhase == PlayerBufferPhase.steady) {
        final rev = _playback.openRevision;
        final req = _playback.generation;
        unawaited(_playback.enqueue(() async {
          if (rev == _playback.openRevision &&
              _isCurrentRequest(req) &&
              _bufferPhase == PlayerBufferPhase.steady) {
            await _setBufferPhase(PlayerBufferPhase.steady);
          }
        }));
      }
      if (transition == NetworkTransition.switchedToCellular &&
          !isBackground &&
          Platform.isAndroid) {
        SmartDialog.showToast('已切换至移动网络');
      }
    }
  }

  void _appendChatMessage(LiveMessage message) {
    if (_roomClosed) return;
    // Reading older history must not turn an active room into an unbounded log.
    final limit = disableAutoScroll.value ? 1000 : 200;
    if (messages.length >= limit) {
      // 直接截断并追加后仅通知一次 UI 重建，减少高并发聊天下的主线程开销。
      // ignore: invalid_use_of_protected_member
      final raw = messages.value;
      raw.removeRange(0, raw.length - limit + 1);
      raw.add(message);
      messages.refresh();
      return;
    }
    messages.add(message);
  }

  void _appendChatMessages(List<LiveMessage> batch) {
    if (_roomClosed || batch.isEmpty) return;
    if (batch.length == 1) {
      _appendChatMessage(batch.first);
      return;
    }
    final limit = disableAutoScroll.value ? 1000 : 200;
    // ignore: invalid_use_of_protected_member
    final raw = messages.value;
    if (batch.length >= limit) {
      raw
        ..clear()
        ..addAll(batch.sublist(batch.length - limit));
    } else {
      final excess = raw.length + batch.length - limit;
      if (excess > 0) {
        raw.removeRange(0, excess);
      }
      raw.addAll(batch);
    }
    messages.refresh();
  }

  final _danmakuFilter = DanmakuFilter();
  bool _backgroundAudioDowngraded = false;

  void _scheduleChatScrollToBottom() {
    if (_chatScrollScheduled || disableAutoScroll.value) return;
    _chatScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chatScrollScheduled = false;
      if (!_roomClosed) chatScrollToBottom();
    });
  }

  ({
    LiveMessage displayMsg,
    List<LiveMessagePart> resolvedParts,
    bool selfMessage,
  })? _filterAndResolveChatMessage(LiveMessage msg) {
    final settings = AppSettingsController.instance;
    final selfMessage = isSelfMessage(msg);
    final decision = _danmakuFilter.evaluate(
      message: msg.message,
      userName: msg.userName,
      keywordRules: settings.shieldList,
      blockedUsers: settings.shieldUserList,
      isSelf: selfMessage,
      mergeDuplicate: settings.danmuMergeDuplicate.value,
      mergeWindowSeconds: settings.danmuMergeWindowSeconds.value,
    );
    if (!decision.shouldDisplay) {
      if (decision.action == DanmakuFilterAction.blockKeyword ||
          decision.action == DanmakuFilterAction.blockUser) {
        Log.d("规则：${decision.matchedRule}\n已屏蔽消息内容：${msg.message}");
      }
      return null;
    }

    final displayMsg =
        decision.action == DanmakuFilterAction.foldDuplicate &&
                decision.displayMessage != null
            ? LiveMessage(
                type: msg.type,
                userName: msg.userName,
                message: decision.displayMessage!,
                color: msg.color,
                data: msg.data,
                userId: msg.userId,
              )
            : msg;

    final resolvedParts = messageParts(displayMsg);
    return (
      displayMsg: displayMsg,
      resolvedParts: resolvedParts,
      selfMessage: selfMessage,
    );
  }

  DanmakuContentItem? _tryBuildDanmakuItem({
    required LiveMessage displayMsg,
    required List<LiveMessagePart> resolvedParts,
    required bool selfMessage,
    required int activeOffset,
  }) {
    final canvas = danmakuController;
    final activeOnScreen = (canvas == null
            ? 0
            : canvas.scrollDanmaku.length + canvas.staticDanmaku.length) +
        activeOffset;
    if (!_danmakuThrottle.allow(
      activeOnScreen: activeOnScreen,
      selfSend: selfMessage,
    )) {
      return null;
    }
    return DanmakuContentItem(
      displayMsg.message,
      extra: displayMsg,
      selfSend: selfMessage,
      spans: resolvedParts.any((p) => p.emoticon != null)
          ? emoticonDanmakuSpans(resolvedParts)
          : null,
      color: Color.fromARGB(
        255,
        displayMsg.color.r,
        displayMsg.color.g,
        displayMsg.color.b,
      ),
    );
  }

  bool _needsEmoticonRetry(
    LiveMessage displayMsg,
    List<LiveMessagePart> resolvedParts,
  ) =>
      resolvedParts.any((p) =>
          p.emoticon == null &&
          (p.text.contains('[') || p.text.contains('/{'))) ||
      (displayMsg.emoticonKey != null &&
          !resolvedParts.any((p) => p.emoticon != null));

  void _scheduleDelayedDanmaku(
    LiveMessage displayMsg,
    bool selfMessage,
    Future<void> pending,
    RoomEmoticons resolver,
  ) {
    final request = _roomRequest;
    _pendingEmoticonDanmaku++;
    unawaited(
      pending.then((_) {
        if (_roomClosed ||
            request != _roomRequest ||
            isBackground ||
            audioOnlyMode.value ||
            !showDanmakuState.value ||
            !liveStatus.value ||
            !identical(resolver, _emoticons)) {
          return;
        }
        final refreshed = messageParts(displayMsg);
        final item = _tryBuildDanmakuItem(
          displayMsg: displayMsg,
          resolvedParts: refreshed,
          selfMessage: selfMessage,
          activeOffset: 0,
        );
        if (item != null) addDanmaku([item]);
      }).whenComplete(() => _pendingEmoticonDanmaku--),
    );
  }

  /// 批量处理同一解码帧/微任务窗口内的 WebSocket 消息（P1-3）
  void onWSMessageBatch(List<LiveMessage> batch) {
    if (_roomClosed || batch.isEmpty) return;
    final chatAppend = <LiveMessage>[];
    final danmakuItems = <DanmakuContentItem>[];
    final canDrawDanmaku = liveStatus.value &&
        !isBackground &&
        !audioOnlyMode.value &&
        showDanmakuState.value;
    final resolver = _emoticons;

    for (final msg in batch) {
      if (msg.type == LiveMessageType.online) {
        online.value = msg.data;
      } else if (msg.type == LiveMessageType.superChat) {
        superChats.add(msg.data);
      } else if (msg.type == LiveMessageType.chat) {
        final prepared = _filterAndResolveChatMessage(msg);
        if (prepared == null) continue;
        chatAppend.add(prepared.displayMsg);
        if (!canDrawDanmaku) continue;

        final pending = _needsEmoticonRetry(
          prepared.displayMsg,
          prepared.resolvedParts,
        )
            ? resolver?.retryIfDue()
            : null;
        if (pending != null &&
            resolver != null &&
            _pendingEmoticonDanmaku < 200) {
          _scheduleDelayedDanmaku(
            prepared.displayMsg,
            prepared.selfMessage,
            pending,
            resolver,
          );
        } else {
          final item = _tryBuildDanmakuItem(
            displayMsg: prepared.displayMsg,
            resolvedParts: prepared.resolvedParts,
            selfMessage: prepared.selfMessage,
            activeOffset: danmakuItems.length,
          );
          if (item != null) danmakuItems.add(item);
        }
      }
    }

    if (chatAppend.isNotEmpty) {
      _appendChatMessages(chatAppend);
      _scheduleChatScrollToBottom();
    }
    if (danmakuItems.isNotEmpty) {
      addDanmaku(danmakuItems);
    }
  }

  /// 接收到WebSocket信息
  void onWSMessage(LiveMessage msg) {
    if (_roomClosed) return;
    if (msg.type == LiveMessageType.chat) {
      final prepared = _filterAndResolveChatMessage(msg);
      if (prepared == null) return;

      _appendChatMessage(prepared.displayMsg);
      _scheduleChatScrollToBottom();
      if (!liveStatus.value ||
          isBackground ||
          audioOnlyMode.value ||
          !showDanmakuState.value) {
        return;
      }

      final resolver = _emoticons;
      final pending = _needsEmoticonRetry(
        prepared.displayMsg,
        prepared.resolvedParts,
      )
          ? resolver?.retryIfDue()
          : null;
      if (pending != null &&
          resolver != null &&
          _pendingEmoticonDanmaku < 200) {
        _scheduleDelayedDanmaku(
          prepared.displayMsg,
          prepared.selfMessage,
          pending,
          resolver,
        );
      } else {
        final item = _tryBuildDanmakuItem(
          displayMsg: prepared.displayMsg,
          resolvedParts: prepared.resolvedParts,
          selfMessage: prepared.selfMessage,
          activeOffset: 0,
        );
        if (item != null) addDanmaku([item]);
      }
    } else if (msg.type == LiveMessageType.online) {
      online.value = msg.data;
    } else if (msg.type == LiveMessageType.superChat) {
      superChats.add(msg.data);
    }
  }

  /// 添加一条系统消息
  void addSysMsg(String msg, {dynamic data}) {
    _appendChatMessage(
      LiveMessage(
        type: LiveMessageType.chat,
        userName: "LiveSysMessage",
        message: msg,
        color: LiveMessageColor.white,
        data: data,
      ),
    );
  }

  /// 接收到WebSocket关闭信息
  void onWSClose(String msg) {
    addSysMsg(msg);
  }

  /// WebSocket准备就绪
  void onWSReady() {
    addSysMsg("弹幕服务器连接正常");
  }

  /// 加载直播间信息
  void loadData({bool reusePrefetch = false}) async {
    resetFollowShortcut();
    if (_roomClosed) return;
    _sessionHadPlayback = false;
    _recoveryStableStart = null;
    _danmakuThrottle.reset();
    _syncDanmakuTierLimits();
    _resetMobileDropState();
    _lastSampledCacheSeconds = null;
    _resetCatchupRate();
    final request = ++_roomRequest;
    final playRequest = _playback.advance();
    _nativePlaybackEvents?.reset();
    _stopDanmaku();
    liveDanmaku = site.liveSite.getDanmaku();
    _openWatch
      ..reset()
      ..start();
    _openMarks.clear();
    startupTiming.value = '';
    _lineWatch.stop();
    _syncNetworkClassFromService();
    _traceSession = StartupTraceRecorder.instance.startAndTrackSession(
      siteId: site.id,
      roomId: roomId,
      networkClass: _networkClass.name,
      deviceTier: _effectiveMobileTier.name,
      performanceMode: AppSettingsController.instance.performanceMode.value,
      usedPlayerPool: usedPooledPlayer,
    );
    // 网络类型判断和播放器初始化都不依赖房间数据，先和下面的请求并行跑，
    // 地址到手时播放器已经就绪，可以直接 open。
    _cellularNetworkFuture = null;
    _qualityLevelFuture = _readQualityLevel();
    if (usesCellularQuality && !_strictDouyinQuality) {
      unawaited(_isCellularNetwork());
    }
    unawaited(initializePlayer().catchError((Object e) {
      Log.d('播放器预热失败：$e');
    }));
    // 只依赖 roomId 的取流请求（B 站清晰度、斗鱼加密串）和房间详情并行发出。
    site.liveSite.prefetchRoom(roomId);
    playUrls.clear();
    currentLineIndex = -1;
    currentLineInfo.value = "";
    try {
      // 打开直播间不弹全屏加载圈：白色转圈会盖住画面，
      // 加载状态由聊天区的系统消息和播放器自身表现。
      loadError.value = false;
      roomOffline.value = false;
      errorMsg.value = '';
      error = null;
      errorStackTrace = null;
      update();
      addSysMsg("正在读取直播间信息");
      final roomSite = site;
      final roomIdToLoad = roomId;
      final roomDetail = await (reusePrefetch
          ? RoomStartupCache.instance.take(roomSite.liveSite, roomIdToLoad)
          : RoomStartupCache.instance.refresh(roomSite.liveSite, roomIdToLoad));
      if (!_isCurrentRoomRequest(request)) return;
      detail.value = roomDetail;
      _traceSession?.mark('detail');
      final liveSite = roomSite.liveSite;
      if (liveSite is DouyinSite) {
        final detailTrace = liveSite.takeLastDetailTrace(roomIdToLoad) ??
            liveSite.takeLastDetailTrace(roomDetail.roomId);
        if (detailTrace != null) {
          _traceSession?.setDetailMetadata(
            source: detailTrace.source,
            apiMs: detailTrace.apiMs,
            htmlMs: detailTrace.htmlMs,
            signMs: detailTrace.signMs,
          );
        }
      } else {
        _traceSession?.setDetailMetadata(source: 'standard');
      }
      if (site.id == Constant.kHuya) _refreshFollowed();
      _markOpen('详情');
      if (!roomDetail.status && !roomDetail.isRecord) {
        _setRoomOffline(roomDetail);
        addHistory();
        return;
      }

      if (site.id == Constant.kDouyin) {
        // 1.6.0之前收藏的WebRid
        // 1.6.0收藏的RoomID
        // 1.6.0之后改回WebRid
        if (detail.value!.roomId != roomId) {
          var oldId = roomId;
          rxRoomId.value = detail.value!.roomId;
          if (followed.value) {
            // 更新关注列表
            DBService.instance.deleteFollow("${site.id}_$oldId");
            DBService.instance.addFollow(
              FollowUser(
                id: "${site.id}_$roomId",
                roomId: roomId,
                siteId: site.id,
                userName: detail.value!.userName,
                face: detail.value!.userAvatar,
                addTime: DateTime.now(),
              ),
            );
          } else {
            followed.value =
                DBService.instance.getFollowExist("${site.id}_$roomId");
          }
        }
      }

      // 取流优先发出，历史记录/关注状态和弹幕不占据网络请求的前置链路。
      getPlayQualites(playRequest);
      getSuperChatMessage(request);

      addHistory();
      // 确认房间关注状态
      _refreshFollowed();
      online.value = detail.value!.online;
      liveStatus.value = detail.value!.status || detail.value!.isRecord;
      if (detail.value!.isRecord) {
        addSysMsg("当前主播未开播，正在轮播录像");
      }
      addSysMsg("开始连接弹幕服务器");
      unawaited(_startDanmakuForDetail(roomDetail, request));
      startLiveDurationTimer(); // 启动开播时长定时器
    } catch (e, stackTrace) {
      if (!_isCurrentRoomRequest(request)) return;
      _traceSession?.recordError(e);
      Log.logPrint(e);
      //SmartDialog.showToast(e.toString());
      loadError.value = true;
      error = e;
      errorStackTrace = stackTrace;
    }
  }

  /// 记录开播链路各阶段耗时，仅在日志开关打开时输出。
  void _markOpen(String name) {
    if (!_openWatch.isRunning) return;
    _openMarks[name] = _openWatch.elapsedMilliseconds;
  }

  void _logOpenDuration() {
    if (!_openWatch.isRunning) return;
    _openWatch.stop();
    if (_openMarks.isEmpty) {
      return;
    }
    var last = 0;
    final segments = <String>[];
    for (final entry in _openMarks.entries) {
      segments.add('${entry.key} ${entry.value - last}ms');
      last = entry.value;
    }
    startupTiming.value = '${segments.join(' · ')} · 合计 ${_openWatch.elapsedMilliseconds}ms';
    if (AppSettingsController.instance.logEnable.value) {
      Log.d('开播耗时 ${startupTiming.value}');
    }
  }

  /// 初始化播放器
  void getPlayQualites(int request) async {
    if (!_isCurrentRequest(request) ||
        roomOffline.value ||
        detail.value == null) return;
    qualites.clear();
    _nativeFpsCeiling = null;
    _nativeDropGuard.reset();
    _windowsDropGuard.reset();
    _mobileDropGuard.reset();
    _qualityDowngradePolicy.reset();
    currentQuality = -1;

    try {
      var playQualites = await _retryPlayRequest(() async {
        final result =
            await site.liveSite.getPlayQualites(detail: detail.value!);
        if (result.isEmpty) throw StateError('播放清晰度列表为空');
        return result;
      }, request);
      if (!_isCurrentRequest(request)) return;
      qualites.value = playQualites;
      _markOpen('清晰度');
      _traceSession?.mark('qualities');
      if (_strictDouyinQuality) {
        _nativeAutoSelection = false;
        currentQuality = playQualites.indexWhere((quality) => quality.isAvailable);
        if (currentQuality < 0) {
          errorMsg.value = '抖音暂未提供可用的独立画质线路';
          return;
        }
        if (currentQuality > 0) {
          SmartDialog.showToast(
            '暂未取得「${playQualites.first.quality}」线路，已选择最高可用档「${playQualites[currentQuality].quality}」',
          );
        }
        getPlayUrl(request: request);
        return;
      }
      final qualityLevel = await getQualityLevel();
      final preferNativeFps =
          AppSettingsController.instance.preferNativeFrameRate.value;
      final cellular =
          preferNativeFps && usesCellularQuality && await _isCellularNetwork();
      if (!_isCurrentRequest(request)) return;
      final tier = _effectiveMobileTier;
      final allowHighFps = !isMobilePlayback ||
          DeviceCapability.instance.allowHighFpsAutoSelection(tier);
      _nativeAutoSelection = preferNativeFps && !cellular && allowHighFps;
      if (qualityLevel == 2) {
        //最高
        currentQuality = 0;
      } else if (qualityLevel == 0) {
        //最低
        currentQuality = playQualites.length - 1;
      } else {
        //中间值
        int middle = (playQualites.length / 2).floor();
        currentQuality = middle;
      }

      if (isMobilePlayback &&
          DeviceCapability.instance.shouldCapInitialQuality(tier) &&
          currentQuality == 0 &&
          playQualites.length > 2) {
        final capped = playQualites.indexWhere(
          (q) => q.isAvailable,
          1,
        );
        if (capped > 0) {
          currentQuality = capped;
        }
      }

      if (_nativeAutoSelection) {
        currentQuality = preferredNativeQuality(playQualites,
            fallback: currentQuality, displayHz: nativeDisplayHz);
      }
      getPlayUrl(request: request);
    } catch (e) {
      if (!_isCurrentRequest(request)) return;
      Log.logPrint(e);
      if (site.id == Constant.kDouyin) {
        errorMsg.value = '未能获取抖音画质线路，请刷新重试';
        return;
      }
      SmartDialog.showToast("无法读取播放清晰度");
    }
  }

  /// 清晰度偏好只取决于当前网络类型，查一次就够。
  /// 提前预热，避免它夹在「房间详情 → 清晰度列表 → 播放地址」的串行链里。
  Future<int> getQualityLevel() {
    return _qualityLevelFuture ??= _readQualityLevel();
  }

  Future<int> _readQualityLevel() async {
    final settings = AppSettingsController.instance;
    final quality = settings.qualityLevel.value;
    final cellularQuality = settings.qualityLevelCellular.value;
    if (quality == cellularQuality || !usesCellularQuality) return quality;
    return await _isCellularNetwork() ? cellularQuality : quality;
  }

  // 桌面没有移动流量画质策略，不调用原生网络查询。
  @visibleForTesting
  bool get usesCellularQuality => Platform.isAndroid || Platform.isIOS;

  Future<bool> _isCellularNetwork() =>
      _cellularNetworkFuture ??= _readCellularNetwork();

  Future<bool> _readCellularNetwork() async {
    try {
      final transports = await Connectivity().checkConnectivity()
          .timeout(const Duration(milliseconds: 700));
      final cellular = transports.contains(ConnectivityResult.mobile) &&
          !transports.contains(ConnectivityResult.wifi) &&
          !transports.contains(ConnectivityResult.ethernet);
      if (_networkClass != NetworkClass.weak) {
        _networkClass = cellular ? NetworkClass.cellular : NetworkClass.wifi;
        _traceSession?.setEnvironment(networkClass: _networkClass.name);
      }
      return cellular;
    } catch (e) {
      Log.logPrint(e);
      return false;
    }
  }

  bool get _strictDouyinQuality {
    final source = site.liveSite;
    return source is DouyinSite && source.strictQuality;
  }

  void getPlayUrl({int? request}) => _loadPlayUrl(request: request);

  void _loadPlayUrl({int? request, int? qualityIndex}) async {
    if (roomOffline.value) return;
    final currentRequest = request ?? _playback.advance();
    final index = qualityIndex ?? currentQuality;
    if (!_isCurrentRequest(currentRequest) ||
        index < 0 ||
        index >= qualites.length ||
        detail.value == null) {
      return;
    }
    final quality = qualites[index];
    final roomDetail = detail.value!;
    try {
      var playUrl = await _retryPlayRequest(() async {
        final result = await site.liveSite
            .getPlayUrls(detail: roomDetail, quality: quality);
        if (result.urls.isEmpty) throw StateError('播放地址列表为空');
        return result;
      }, currentRequest);
      if (!_isCurrentRequest(currentRequest)) return;
      // Manual quality choices are never replaced by automatic master selection.
      if (_nativeAutoSelection && AppSettingsController.instance.preferNativeFrameRate.value) {
        final ceiling = _nativeFpsCeiling;
        final displayHz = ceiling != null &&
                (nativeDisplayHz <= 0 || ceiling < nativeDisplayHz)
            ? ceiling
            : nativeDisplayHz;
        playUrl = await preferNativeHls(
          playUrl,
          displayHz: displayHz,
          maxFrameRate: ceiling,
        );
        if (playUrl.urls.isEmpty) throw StateError('此清单没有符合稳定播放要求的帧率档位');
        if (!_isCurrentRequest(currentRequest)) return;
      }
      _nativeVariants = playUrl.nativeVariants;
      final urls = [...playUrl.urls];
      final servedQuality = playUrl.actualQuality ?? quality.quality;
      final preferred = playUrl.selectedNativeVariant == null
          ? PlaybackRouteHistory.instance.select(site.id, servedQuality, urls)
          : 0;
      final shouldProbe = playUrl.selectedNativeVariant == null &&
          urls.length >= 2 &&
          enableRouteProbe &&
          AppSettingsController.instance.streamRouteProbeEnable.value &&
          !PlaybackRouteHistory.instance
              .hasProvenRoute(site.id, servedQuality, urls);
      if (preferred > 0) urls.insert(0, urls.removeAt(preferred));
      final boundedUrls = (isMobilePlayback &&
              _networkClass == NetworkClass.weak &&
              urls.length > 2)
          ? [
              urls.first,
              site.id == Constant.kDouyin
                  ? urls.skip(1).firstWhere(
                      (url) => PlayerProfile.isHlsUrl(url) !=
                          PlayerProfile.isHlsUrl(urls.first),
                      orElse: () => urls[1],
                    )
                  : urls[1],
            ]
          : urls;
      playUrls.value = boundedUrls;
      _markOpen('地址');
      _traceSession?.mark('playUrl');
      playHeaders = playUrl.headers;
      currentQuality = index;
      _updatePlayingQuality(playUrl, quality);
      currentLineIndex = 0;
      currentLineInfo.value = "线路1";
      mediaErrorRetryCount = 0;
      errorMsg.value = '';
      initPlaylist(currentRequest);
      if (shouldProbe) {
        unawaited(_probeStartupBackup(
            currentRequest, boundedUrls, servedQuality, playUrl.headers));
      }
    } catch (e) {
      if (!_isCurrentRequest(currentRequest)) return;
      Log.logPrint(e);
      if (site.id == Constant.kHuya && e is StateError) {
        errorMsg.value = e.message.toString();
      }
      if (site.id == Constant.kDouyin) {
        final message = '暂未取得「${quality.quality}」线路，请刷新重试';
        if (playUrls.isEmpty) errorMsg.value = message;
        SmartDialog.showToast(message);
        return;
      }
      SmartDialog.showToast("无法读取播放地址");
    }
  }

  void _updatePlayingQuality(LivePlayUrl playUrl, LivePlayQuality requested) {
    _requestedQuality = requested.quality;
    _actualQuality = playUrl.actualQuality;
    _showPlayingQuality(playUrl.selectedNativeVariant);
  }

  void _showPlayingQuality(NativeHlsVariant? variant) {
    final label = Utils.playbackQualityLabel(_requestedQuality, _actualQuality);
    if (variant == null) {
      currentQualityInfo.value = label;
      return;
    }
    final fps = 'HLS · ${variant.frameRate.toStringAsFixed(2)}fps（清单标称）';
    currentQualityInfo.value =
        _actualQuality == null ? fps : '$label · $fps';
  }

  void changePlayLine(int index) {
    if (roomOffline.value) return;
    if (index < 0 || index >= playUrls.length) return;
    final preserveFrame = firstFrameRendered.value;
    _playback.bufferingTimer?.cancel();
    _playback.waitingForNetwork = false;
    _playback.resetRecoveryBackoff();
    currentLineIndex = index;
    //重置错误次数
    mediaErrorRetryCount = 0;
    setPlayer(preserveLastFrame: preserveFrame);
  }

  Future<void> _probeStartupBackup(int request, List<String> urls,
      String quality, Map<String, String>? headers) async {
    final revision = _playback.openRevision;
    final backup = await routeProber.selectFastest(
        site: site.id, quality: quality, urls: urls, headers: headers,
        recordHistory: false);
    bool current() => _isCurrentRequest(request) &&
        revision == _playback.openRevision && currentLineIndex == 0 &&
        !isBackground && liveStatus.value && !hasPlayed.value &&
        _playback.recovery == null;
    if (backup <= 0 || backup >= urls.length || !current()) return;
    _playback.startupProbeTimer = Timer(const Duration(seconds: 3), () {
      if (current()) changePlayLine(backup);
    });
  }

  void initPlaylist(int request) {
    if (!_isCurrentRequest(request)) return;
    // Initial play and manual/recovery actions must share the same pending key.
    // Otherwise an action during startup can queue a second open after first frame.
    unawaited(setPlayer());
  }
  PlayerBufferPhase get _initialPlaybackPhase =>
      (isMobilePlayback && AppSettingsController.instance.playerBufferMode.value == 0)
          ? PlayerBufferPhase.firstFrame
          : PlayerBufferPhase.startup;

  Future<void> setPlayer({bool preserveLastFrame = false}) async {
    if (roomOffline.value) return;
    if (currentLineIndex < 0 || currentLineIndex >= playUrls.length) return;
    final shadowSwitch = _isShadowLineSwitch;
    final keepFrame = shadowSwitch || preserveLastFrame;
    if (site.id != Constant.kDouyin) _playback.cancelWatchdogs();
    currentLineInfo.value = "线路${currentLineIndex + 1}";
    errorMsg.value = "";
    final request = _playback.generation;
    final lineIndex = currentLineIndex;
    final mediaUrl = playUrls[lineIndex];
    final headers = playHeaders;
    final key = (request, lineIndex, mediaUrl, headers);
    await _playback.open(key, (isLatest) async {
      bool isCurrent() =>
          isLatest() && _isCurrentRequest(request) && currentLineIndex == lineIndex;
      if (!isCurrent()) return;
      if (site.id == Constant.kDouyin) _playback.cancelWatchdogs();
      try {
        await initializePlayer();
        if (!isCurrent()) return;
        var url = mediaUrl;
        if (AppSettingsController.instance.playerForceHttps.value) {
          url = url.replaceAll('http://', 'https://');
        }
        hasPlayed.value = false;
        if (!keepFrame) {
          firstFrameRendered.value = false;
        }
        _recoveryStableStart = null;
        playbackDiagnostics?.reset();
        _nativeDropGuard.reset();
        _windowsDropGuard.reset();
        _mobileDropGuard.reset();
        _lastSampledCacheSeconds = null;
        _resetCatchupRate();
        _liveLagBaseline = null;
        _previousLagSample = null;
        final isHls = PlayerProfile.isHlsUrl(url);
        final initialPhase = _initialPlaybackPhase;
        await _setBufferPhase(initialPhase, isHls: isHls);
        if (!isCurrent()) return;
        final nativePlayer = tryNativePlatform();
        if (nativePlayer != null) {
          try {
            await nativePlayer.setProperty(
              'demuxer-lavf-o',
              PlayerProfile.demuxerLavfO(
                isHls: isHls,
                fastStart: initialPhase == PlayerBufferPhase.firstFrame,
              ),
            );
          } catch (e) {
            Log.d('更新解复用参数失败：$e');
          }
          if (!isCurrent()) return;
        }
        _openingRoute = (site.id, _routeQuality, mediaUrl);
        _lineWatch..reset()..start();
        _markOpen('提交开流');
        _traceSession?.mark('open');
        final native = await _prepareNativePlaybackEvents();
        if (!isCurrent()) return;
        final revision = _playback.openRevision;
        if (native != null && _nativePlaybackEvents != null) {
          int? prevEntryId;
          try {
            prevEntryId = int.tryParse(await native.getProperty('playlist/0/id'));
          } catch (_) {}
          if (!isCurrent()) return;
          _nativePlaybackEvents?.beginOpen(revision, ignoreEntryId: prevEntryId);
        }
        final videoOutputWatch = Stopwatch()..start();
        final startupTimeout = site.id == Constant.kDouyin
            ? const Duration(seconds: 7)
            : Duration(seconds: playUrls.length > 1 ? 10 : 15);
        _playback.startupProgressTimer = Timer(startupTimeout, () {
          _playback.startupProgressTimer = null;
          if (!isCurrent() || hasPlayed.value || _pauseBackgroundRecovery) return;
          unawaited(_recoverPlayback(
            error: '${site.name}线路起播超时',
            startup: true,
            nativeTerminal: true,
          ));
        });
        await player.open(Media(url, httpHeaders: headers));
        if (native != null &&
            isCurrent() &&
            !usedPooledPlayer &&
            !_observedVideoOutput &&
            !audioOnlyMode.value) {
          _observedVideoOutput = true;
          unawaited(videoController.waitUntilFirstFrameRendered.then((_) {
            if (!isCurrent()) return;
            firstFrameRendered.value = true;
            _traceSession?.mark('firstFrame');
            Log.d('视频输出就绪 ${videoOutputWatch.elapsedMilliseconds}ms（播放器回调）');
          }).catchError((Object error) => Log.d('视频输出计时失败：$error')));
        }
        if (isCurrent() && (audioOnlyMode.value || _backgroundAudioDowngraded)) {
          await setVideoTrackEnabled(false);
        }
        if (native != null && isCurrent()) {
          try {
            final entry = int.tryParse(await native.getProperty('playlist/0/id'));
            if (!isCurrent()) return;
            if (entry != null) {
              _nativePlaybackEvents?.track(revision, entry);
            } else {
              _nativePlaybackEvents?.finishOpenWithoutEntry(revision);
            }
          } catch (e) {
            _nativePlaybackEvents?.finishOpenWithoutEntry(revision);
            Log.d('读取播放条目失败：${e.runtimeType}');
          }
        }
      } catch (e) {
        if (!isCurrent()) return;
        Log.logPrint(e);
        if (site.id == Constant.kDouyin) {
          _checkPlaybackFailure(error: '抖音线路打开失败', nativeTerminal: true);
          return;
        }
        if (await _confirmRoomOffline(request)) return;
        if (!isCurrent()) return;
        _checkPlaybackFailure(
          error: '${site.name}线路打开失败',
          startup: !hasPlayed.value,
          nativeTerminal: true,
        );
      }
    });
  }

  Future<void> _setAdaptiveBuffer(bool raised) => _setBufferPhase(
        raised ? PlayerBufferPhase.adaptive : PlayerBufferPhase.startup,
      );

  Future<void> _setBufferPhase(
    PlayerBufferPhase phase, {
    bool isHls = false,
  }) async {
    try {
      final native = tryNativePlatform();
      if (native == null) return;
      final profile = buildPlayerProfile(phase: phase, isHls: isHls);
      await native.setProperty('cache-pause-wait', profile.cachePauseWait);
      await native.setProperty(
        'cache-pause-initial',
        profile.cachePauseInitial,
      );
      await native.setProperty('cache-secs', '${profile.cacheSecs}');
      await native.setProperty(
        'demuxer-max-bytes',
        '${profile.demuxerMaxBytes}',
      );
      await native.setProperty(
        'demuxer-lavf-probesize',
        profile.demuxerLavfProbesize,
      );
      await native.setProperty(
        'demuxer-lavf-analyzeduration',
        profile.demuxerLavfAnalyzeduration,
      );
      _bufferPhase = phase;
    } catch (error) {
      Log.d('更新缓冲门槛失败：$error');
    }
  }

  Future<NativePlayer?> _prepareNativePlaybackEvents() async {
    if (!Platform.isWindows && !Platform.isAndroid) return null;
    try {
      final native = player.platform;
      if (native is! NativePlayer) return null;
      final handle = await native.handle;
      if (_roomClosed || handle == 0) return null;
      if (_nativePlaybackEvents?.isDisposed ?? false) {
        _nativePlaybackEvents = null;
      }
      _nativePlaybackEvents ??= NativePlaybackEvents(handle, (revision, error) {
        if (revision == _playback.openRevision) {
          _checkPlaybackFailure(error: 'libmpv ($error)', nativeTerminal: true);
        }
      });
      _nativePlaybackEvents!.reset();
      return native;
    } catch (_) {
      return null;
    }
  }

  @override
  void mediaEnd() {
    _checkPlaybackFailure();
  }

  int mediaErrorRetryCount = 0;
  Duration? _recoveryStableStart;
  bool _sessionHadPlayback = false;
  @override
  void mediaError(String error) {
    final isFatalOpenError = error.startsWith('Failed to open ');
    if ((_nativePlaybackEvents?.tracking ?? false) && !isFatalOpenError) {
      return;
    }
    _checkPlaybackFailure(error: error, nativeTerminal: isFatalOpenError);
  }

  void _checkPlaybackFailure({
    String? error,
    bool startup = false,
    bool nativeTerminal = false,
  }) {
    if (_pauseBackgroundRecovery) {
      _pendingForegroundRecovery = true;
      return;
    }
    if (_roomClosed ||
        roomOffline.value ||
        _playback.waitingForNetwork ||
        _playback.retryExhausted ||
        (!nativeTerminal && _playback.recovery != null) ||
        playUrls.isEmpty ||
        (!nativeTerminal && (_playback.failureTimer?.isActive ?? false))) {
      return;
    }
    final request = _playback.generation;
    final revision = _playback.openRevision;
    final line = currentLineIndex;
    final position = player.state.position;
    // SDK 的错误流包含可恢复的解码和网络日志，不能每条日志都清空视频重连。
    _playback.failureTimer?.cancel();
    _playback.failureTimer = Timer(const Duration(seconds: 3), () {
      _playback.failureTimer = null;
      if (_pauseBackgroundRecovery) {
        _pendingForegroundRecovery = true;
        return;
      }
      if (!_isCurrentRequest(request) ||
          currentLineIndex != line ||
          revision != _playback.openRevision) {
        return;
      }
      final state = player.state;
      if (state.position > position ||
          (!nativeTerminal && state.playing && !state.buffering && !state.completed)) {
        return;
      }
      // 结束通知可能属于上一条流，只有当前流也结束时才恢复。
      if (error == null && !state.completed) return;
      _recoverPlayback(
        error: error,
        startup: startup,
        nativeTerminal: nativeTerminal,
      );
    });
  }

  Future<void> _recoverPlayback({
    String? error,
    bool startup = false,
    bool nativeTerminal = false,
    bool immediate = false,
  }) async {
    final request = _playback.generation;
    if (_playback.recovery != null ||
        !_isCurrentRequest(request) ||
        _playback.waitingForNetwork ||
        _playback.retryExhausted ||
        playUrls.isEmpty) {
      return;
    }
    if (!immediate) {
      if (_playback.consecutiveRecoveryFailures >=
          PlaybackSession.maxConsecutiveRecoveryFailures) {
        _playback.retryExhausted = true;
        _playback.cancelWatchdogs();
        errorMsg.value = '网络连接不稳定，已暂停自动重连，请检查网络或点击刷新';
        return;
      }
      if (_playback.consecutiveRecoveryFailures > 0) {
        if (_playback.retryBackoffTimer?.isActive ?? false) return;
        final jitterMs =
            (recoveryBackoffJitterMs ?? () => _backoffRandom.nextInt(301))();
        final delay = _playback.nextBackoffDelay(
          _playback.consecutiveRecoveryFailures,
          jitterMs: jitterMs,
        );
        final backoffRevision = _playback.openRevision;
        _playback.retryBackoffTimer = Timer(delay, () {
          _playback.retryBackoffTimer = null;
          if (!_isCurrentRequest(request) ||
              backoffRevision != _playback.openRevision ||
              _playback.waitingForNetwork ||
              _playback.retryExhausted ||
              _pauseBackgroundRecovery ||
              roomOffline.value) {
            return;
          }
          unawaited(_recoverPlayback(
            error: error,
            startup: startup,
            nativeTerminal: nativeTerminal,
            immediate: true,
          ));
        });
        return;
      }
    }
    final originalLine = currentLineIndex;
    final position = player.state.position;
    final openRevision = _playback.openRevision;
    bool stillStalled() {
      if (!_isCurrentRequest(request) ||
          _pauseBackgroundRecovery ||
          currentLineIndex != originalLine ||
          openRevision != _playback.openRevision) {
        return false;
      }
      final state = player.state;
      return state.position <= position &&
          (nativeTerminal || !(state.playing && !state.buffering && !state.completed));
    }
    final recovery = _playback.recovery = Object();
    _playback.bufferingTimer?.cancel();
    try {
      if (site.id == Constant.kDouyin && stillStalled()) {
        final shouldRefreshEarly =
            _sessionHadPlayback && currentLineIndex >= 1;
        if (!shouldRefreshEarly && currentLineIndex + 1 < playUrls.length) {
          _playback.consecutiveRecoveryFailures++;
          PlaybackRouteHistory.instance.failure(
              site.id, _routeQuality, playUrls[originalLine]);
          currentLineIndex++;
          await setPlayer(preserveLastFrame: firstFrameRendered.value);
          return;
        }
        if (mediaErrorRetryCount == 0 &&
            currentQuality >= 0 && currentQuality < qualites.length &&
            detail.value != null) {
          _playback.consecutiveRecoveryFailures++;
          await _recoverDouyinRoutes(stillStalled);
          return;
        }
        if (currentLineIndex + 1 < playUrls.length) {
          _playback.consecutiveRecoveryFailures++;
          PlaybackRouteHistory.instance.failure(
              site.id, _routeQuality, playUrls[originalLine]);
          currentLineIndex++;
          await setPlayer(preserveLastFrame: firstFrameRendered.value);
          return;
        }
      }
      if (await _confirmRoomOffline(request)) return;
      // 网络核验期间可能已经自然恢复或被手动切线，不再打断新连接。
      if (!stillStalled()) {
        if (player.state.position > position) {
          _playback.resetRecoveryBackoff();
        }
        return;
      }
      _playback.consecutiveRecoveryFailures++;
      PlaybackRouteHistory.instance.failure(site.id, _routeQuality, playUrls[currentLineIndex]);
      _lineWatch.stop();
      // 首次无进展且已有备用流，不再串行等待同一平台重新签名取流。
      // 播放中断流仍保留下面的鉴权更新流程。
      if (startup && !hasPlayed.value && currentLineIndex + 1 < playUrls.length) {
        currentLineIndex++;
        mediaErrorRetryCount = 0;
        await setPlayer(preserveLastFrame: firstFrameRendered.value);
        return;
      }
      final canRefreshPlayUrl = site.id == Constant.kHuya ||
          site.id == Constant.kBiliBili ||
          (site.id == Constant.kDouyu && site.liveSite is DouyuSite);
      if (canRefreshPlayUrl &&
          detail.value != null &&
          currentQuality >= 0 &&
          currentQuality < qualites.length) {
        final line = currentLineIndex;
        final oldUri = Uri.tryParse(playUrls[line]);
        try {
          var targetDetail = detail.value!;
          if (site.id == Constant.kDouyu && site.liveSite is DouyuSite) {
            final refreshedData = await (site.liveSite as DouyuSite)
                .refreshPlaySign(targetDetail.roomId)
                .timeout(const Duration(seconds: 4));
            if (!stillStalled()) return;
            if (refreshedData.isNotEmpty) {
              targetDetail = targetDetail.copyWith(data: refreshedData);
              detail.value = targetDetail;
            }
          }
          var fresh = await site.liveSite
              .getPlayUrls(
                detail: targetDetail,
                quality: qualites[currentQuality],
              )
              .timeout(const Duration(seconds: 4));
          if (!stillStalled()) return;
          if (_nativeAutoSelection && AppSettingsController.instance.preferNativeFrameRate.value) {
            fresh = await preferNativeHls(fresh,
                displayHz: nativeDisplayHz, maxFrameRate: _nativeFpsCeiling);
            if (!stillStalled()) return;
          }
          if (fresh.urls.isNotEmpty) {
            _nativeVariants = fresh.nativeVariants;
            final sameLine = fresh.urls.indexWhere((url) {
              final uri = Uri.tryParse(url);
              return uri?.host == oldUri?.host && uri?.path == oldUri?.path;
            });
            playUrls.value = fresh.urls;
            playHeaders = fresh.headers;
            _updatePlayingQuality(fresh, qualites[currentQuality]);
            currentLineIndex = sameLine >= 0 ? sameLine : -1;
          }
        } catch (e) {
          Log.d('${site.name}重新获取播放地址失败：${e.runtimeType}');
          if (!stillStalled()) return;
        }
        if (!_isCurrentRequest(request) || _pauseBackgroundRecovery) return;
      }
      // 优先切换备用线路，不在已失效的 CDN 上连续等待。
      if (currentLineIndex + 1 < playUrls.length) {
        currentLineIndex++;
        mediaErrorRetryCount = 0;
        await setPlayer(preserveLastFrame: firstFrameRendered.value);
      } else if (mediaErrorRetryCount < 2) {
        mediaErrorRetryCount++;
        await setPlayer(preserveLastFrame: firstFrameRendered.value);
      } else if (_strictDouyinQuality) {
        errorMsg.value = '「$_requestedQuality」线路均无法播放，请刷新或手动切换画质';
      } else if (error == null) {
        errorMsg.value = '直播连接已中断，请刷新重试';
      } else {
        errorMsg.value = "播放失败";
        if (!isBackground) {
          SmartDialog.showToast("播放失败:$error");
        }
      }
    } finally {
      if (identical(_playback.recovery, recovery)) _playback.recovery = null;
      // 核验期间进度恢复但仍处于缓冲时，继续观察，不能丢失看门狗。
      if (_isCurrentRequest(request) &&
          !_pauseBackgroundRecovery &&
          !_playback.waitingForNetwork &&
          !_playback.retryExhausted &&
          currentLineIndex == originalLine &&
          player.state.buffering &&
          player.state.position > position) {
        mediaBuffering(true);
      }
    }
  }

  Future<void> _recoverDouyinRoutes(bool Function() stillStalled) async {
    final source = site.liveSite;
    final qualityIndex = currentQuality;
    final quality = qualites[qualityIndex];
    final args = detail.value?.danmakuData;
    final id = args is DouyinDanmakuArgs ? args.webRid : roomId;
    PlaybackRouteHistory.instance.failure(site.id, _routeQuality, playUrls[currentLineIndex]);
    try {
      final refresh = source.refreshRoomDetail(roomId: id);
      final freshRoom = await (source is DouyinSite
          ? refresh
          : refresh.timeout(const Duration(seconds: 3)));
      if (!stillStalled()) return;
      if (!freshRoom.status && !freshRoom.isRecord) {
        _setRoomOffline(freshRoom);
        return;
      }
      final qualities = await source.getPlayQualites(detail: freshRoom);
      if (!stillStalled()) return;
      for (final freshQuality in qualities) {
        if (freshQuality.quality != quality.quality ||
            (!_strictDouyinQuality && freshQuality.sort != quality.sort)) continue;
        var fresh = await source.getPlayUrls(detail: freshRoom, quality: freshQuality);
        if (!stillStalled()) return;
        if (_nativeAutoSelection && AppSettingsController.instance.preferNativeFrameRate.value) {
          fresh = await preferNativeHls(fresh,
              displayHz: nativeDisplayHz, maxFrameRate: _nativeFpsCeiling);
          if (!stillStalled()) return;
        }
        final newLine = fresh.urls.indexWhere((url) => !playUrls.contains(url));
        final nextLine = newLine >= 0
            ? newLine
            : fresh.urls.indexOf(playUrls[currentLineIndex]);
        if (nextLine >= 0) {
          final urls = [...fresh.urls];
          urls.insert(0, urls.removeAt(nextLine));
          qualites[qualityIndex] = freshQuality;
          playUrls.value = urls;
          playHeaders = fresh.headers;
          _nativeVariants = fresh.nativeVariants;
          _updatePlayingQuality(fresh, freshQuality);
          currentLineIndex = 0;
          mediaErrorRetryCount++;
          await setPlayer(preserveLastFrame: firstFrameRendered.value);
          return;
        }
        break;
      }
      if (_strictDouyinQuality &&
          !qualities.any((q) => q.quality == quality.quality && q.isAvailable)) {
        errorMsg.value = '抖音当前未提供「${quality.quality}」线路，请刷新或手动切换画质';
        return;
      }
    } catch (e) {
      Log.d('抖音刷新播放地址失败：${e.runtimeType}');
    }
    if (!stillStalled()) return;
    mediaErrorRetryCount++;
    await setPlayer(preserveLastFrame: firstFrameRendered.value);
  }

  void _scheduleSteadyBufferTimer(int request, int revision) {
    if (_roomClosed ||
        isBackground ||
        roomOffline.value ||
        playUrls.isEmpty ||
        tryNativePlatform() == null ||
        AppSettingsController.instance.playerBufferMode.value != 0 ||
        _bufferPhase != PlayerBufferPhase.startup ||
        _playback.steadyBufferTimer != null) {
      return;
    }
    _playback.steadyBufferTimer = Timer(const Duration(seconds: 9), () {
      _playback.steadyBufferTimer = null;
      if (!_isCurrentRequest(request) ||
          revision != _playback.openRevision ||
          isBackground ||
          roomOffline.value ||
          player.state.buffering ||
          _bufferPhase != PlayerBufferPhase.startup ||
          AppSettingsController.instance.playerBufferMode.value != 0) {
        return;
      }
      unawaited(_playback.enqueue(() async {
        if (revision == _playback.openRevision &&
            _isCurrentRequest(request) &&
            !isBackground &&
            _bufferPhase == PlayerBufferPhase.startup) {
          await _setBufferPhase(PlayerBufferPhase.steady);
        }
      }));
    });
  }

  @override
  void mediaPosition(Duration position) {
    super.mediaPosition(position);
    if (position > Duration.zero) {
      _sessionHadPlayback = true;
      _playback.startupProbeTimer?.cancel();
      if (!firstFrameRendered.value) {
        firstFrameRendered.value = true;
      }
      _traceSession?.mark('position');
      _traceSession?.mark('firstFrame');
    }
    if (mediaErrorRetryCount > 0 &&
        position > Duration.zero &&
        !player.state.buffering) {
      final start = _recoveryStableStart ??= position;
      if (position - start >= const Duration(seconds: 10)) {
        mediaErrorRetryCount = 0;
        _recoveryStableStart = null;
      }
    }
    if (position > Duration.zero && _lineWatch.isRunning && !_roomClosed &&
        !roomOffline.value && !isBackground) {
      _lineWatch.stop();
      final route = _openingRoute;
      if (route != null) {
        PlaybackRouteHistory.instance.success(route.$1, route.$2, route.$3, _lineWatch.elapsed);
      }
    }
    if (position > Duration.zero && !player.state.buffering) {
      _playback.startupProgressTimer?.cancel();
      _playback.startupProgressTimer = null;
      _playback.waitingForNetwork = false;
      _playback.resetRecoveryBackoff();
    }
    if (position > Duration.zero && _openMarks.containsKey('提交开流')) {
      // open() completes when mpv accepts the command, not when playback starts.
      _markOpen('播放进度');
      _logOpenDuration();
    }
    if (position > Duration.zero &&
        !_roomClosed &&
        !isBackground &&
        !roomOffline.value &&
        playUrls.isNotEmpty &&
        tryNativePlatform() != null &&
        AppSettingsController.instance.playerBufferMode.value == 0) {
      final request = _playback.generation;
      final revision = _playback.openRevision;
      if (_bufferPhase == PlayerBufferPhase.firstFrame &&
          _playback.firstFrameTimer == null) {
        _playback.firstFrameTimer =
            Timer(const Duration(milliseconds: 1200), () {
          _playback.firstFrameTimer = null;
          if (!_isCurrentRequest(request) ||
              revision != _playback.openRevision ||
              isBackground ||
              roomOffline.value ||
              _bufferPhase != PlayerBufferPhase.firstFrame ||
              AppSettingsController.instance.playerBufferMode.value != 0) {
            return;
          }
          unawaited(_playback.enqueue(() async {
            if (revision == _playback.openRevision &&
                _isCurrentRequest(request) &&
                !isBackground &&
                _bufferPhase == PlayerBufferPhase.firstFrame) {
              await _setBufferPhase(PlayerBufferPhase.startup);
              if (revision == _playback.openRevision &&
                  _isCurrentRequest(request) &&
                  !player.state.buffering) {
                _scheduleSteadyBufferTimer(request, revision);
              }
            }
          }));
        });
      } else if (_bufferPhase == PlayerBufferPhase.startup &&
          _playback.steadyBufferTimer == null) {
        _scheduleSteadyBufferTimer(request, revision);
      }
    }
  }

  double? _currentBufferSeconds() {
    final sampled = _lastSampledCacheSeconds;
    if (sampled != null && sampled.isFinite) return sampled;
    try {
      final ahead = player.state.buffer - player.state.position;
      return ahead <= Duration.zero ? 0.0 : ahead.inMilliseconds / 1000.0;
    } catch (_) {
      return null;
    }
  }

  void _triggerRouteSwitchFade() {
    routeSwitchFading.value = true;
    _routeSwitchFadeTimer?.cancel();
    _routeSwitchFadeTimer = Timer(const Duration(milliseconds: 150), () {
      _routeSwitchFadeTimer = null;
      if (!_roomClosed) {
        routeSwitchFading.value = false;
      }
    });
  }

  Future<void> _tryDouyinShadowSwitch(
    int request,
    int revision,
    int line,
    Duration position,
  ) async {
    if (_roomClosed ||
        !_isCurrentRequest(request) ||
        revision != _playback.openRevision ||
        currentLineIndex != line ||
        isBackground ||
        !liveStatus.value ||
        !hasPlayed.value ||
        _playback.recovery != null ||
        !player.state.buffering ||
        player.state.position > position ||
        line + 1 >= playUrls.length) {
      return;
    }
    final cached = _currentBufferSeconds();
    if (cached == null || cached >= 1.0) return;
    final now = qualityPolicyClock();
    final lastSwitchAt = _lastDouyinShadowSwitchAt;
    if (lastSwitchAt != null &&
        now.difference(lastSwitchAt) < const Duration(seconds: 10)) {
      return;
    }

    final nextUrl = playUrls[line + 1];
    final ok = await routeProber.probeSingle(
      nextUrl,
      headers: playHeaders,
      timeout: const Duration(milliseconds: 500),
    );
    if (!ok ||
        _roomClosed ||
        !_isCurrentRequest(request) ||
        revision != _playback.openRevision ||
        currentLineIndex != line ||
        isBackground ||
        !liveStatus.value ||
        _playback.recovery != null ||
        !player.state.buffering ||
        player.state.position > position ||
        line + 1 >= playUrls.length) {
      return;
    }

    PlaybackRouteHistory.instance.slow(site.id, _routeQuality, playUrls[line]);
    _lastDouyinShadowSwitchAt = qualityPolicyClock();
    _triggerRouteSwitchFade();
    _isShadowLineSwitch = true;
    try {
      changePlayLine(line + 1);
    } finally {
      _isShadowLineSwitch = false;
    }
  }

  @override
  void mediaBuffering(bool buffering) {
    if (!buffering) {
      final watch = _playback.rebufferWatch..stop();
      final watchElapsed = watch.elapsed;
      final startedAt = _rebufferStartedAt;
      _rebufferStartedAt = null;
      final clockElapsed = startedAt != null
          ? qualityPolicyClock().difference(startedAt)
          : Duration.zero;
      final rebufferElapsed =
          clockElapsed > watchElapsed ? clockElapsed : watchElapsed;
      final route = _openingRoute;
      if (route != null && !isBackground) {
        PlaybackRouteHistory.instance.rebuffer(route.$1, route.$2, route.$3, rebufferElapsed);
      }
      watch.reset();
      _playback.bufferingTimer?.cancel();
      _playback.bufferingTimer = null;
      _playback.shortBufferingTimer?.cancel();
      _playback.shortBufferingTimer = null;
      _playback.shadowSwitchTimer?.cancel();
      _playback.shadowSwitchTimer = null;
      if (rebufferElapsed > Duration.zero &&
          hasPlayed.value &&
          !isBackground &&
          !roomOffline.value &&
          !_roomClosed) {
        _qualityDowngradePolicy.recordRebuffer(
          rebufferElapsed,
          qualityPolicyClock(),
        );
        _evaluateAdaptiveQualityDowngrade();
      }
      return;
    }
    if (_playback.bufferingTimer?.isActive ?? false) return;
    if (_roomClosed ||
        _pauseBackgroundRecovery ||
        _playback.waitingForNetwork ||
        _playback.retryExhausted ||
        playUrls.isEmpty) {
      return;
    }
    _resetCatchupRate();
    if (hasPlayed.value &&
        _bufferPhase == PlayerBufferPhase.firstFrame &&
        AppSettingsController.instance.playerBufferMode.value == 0) {
      _playback.firstFrameTimer?.cancel();
      _playback.firstFrameTimer = null;
      final fallbackRev = _playback.openRevision;
      final fallbackReq = _playback.generation;
      unawaited(_playback.enqueue(() async {
        if (fallbackRev == _playback.openRevision &&
            _isCurrentRequest(fallbackReq) &&
            _bufferPhase == PlayerBufferPhase.firstFrame) {
          await _setBufferPhase(PlayerBufferPhase.startup);
        }
      }));
    }
    final newRebuffer = hasPlayed.value && !_playback.rebufferWatch.isRunning;
    if (newRebuffer) {
      _playback.rebufferWatch.start();
      _rebufferStartedAt = qualityPolicyClock();
    }
    final request = _playback.generation;
    final line = currentLineIndex;
    final position = player.state.position;
    final revision = _playback.openRevision;
    // 多线路起播无进展时提早试备用线；单线路保留15秒宽限。
    final hasBackup = line + 1 < playUrls.length;
    final adaptive = AppSettingsController.instance.playerBufferMode.value == 0;
    if (site.id == Constant.kDouyin &&
        hasPlayed.value &&
        hasBackup &&
        enableRouteProbe &&
        !(_playback.shadowSwitchTimer?.isActive ?? false)) {
      _playback.shadowSwitchTimer = Timer(const Duration(seconds: 3), () {
        _playback.shadowSwitchTimer = null;
        unawaited(_tryDouyinShadowSwitch(request, revision, line, position));
      });
    }
    if (newRebuffer && (hasBackup || adaptive)) {
      _playback.shortBufferingTimer = Timer(const Duration(seconds: 1), () {
        _playback.shortBufferingTimer = null;
        if (!_isCurrentRequest(request) ||
            revision != _playback.openRevision ||
            currentLineIndex != line ||
            _pauseBackgroundRecovery ||
            !liveStatus.value ||
            _playback.recovery != null ||
            !player.state.buffering ||
            player.state.position > position) {
          return;
        }
        final start = _playback.rebufferBurstStart;
        if (start == null || position < start ||
            position - start > const Duration(seconds: 20)) {
          _playback.rebufferBurstStart = position;
          _playback.rebufferBurstCount = 0;
        }
        // 一次长缓冲仍由原看门狗处理。反复短卡则提前换同画质备用线。
        final count = ++_playback.rebufferBurstCount;
        if (adaptive && count == 2 && !_adaptiveBufferRaised) {
          _playback.steadyBufferTimer?.cancel();
          _playback.steadyBufferTimer = null;
          unawaited(_playback.enqueue(() async {
            if (revision == _playback.openRevision && _isCurrentRequest(request)) {
              await _setAdaptiveBuffer(true);
            }
          }));
        }
        if (count >= 3 && hasBackup) {
          PlaybackRouteHistory.instance.failure(site.id, _routeQuality, playUrls[line]);
          changePlayLine(line + 1);
        }
      });
    }
    final timeout = Duration(seconds:
        site.id == Constant.kDouyin && hasPlayed.value && hasBackup
            ? 4
            : hasPlayed.value || playUrls.length > 1 ? 8 : 15);
    _playback.bufferingTimer = Timer(timeout, () {
      _playback.bufferingTimer = null;
      if (!_isCurrentRequest(request) ||
          currentLineIndex != line ||
          _pauseBackgroundRecovery ||
          !liveStatus.value ||
          !player.state.buffering) {
        return;
      }
      if (player.state.position > position) {
        // 仍有播放进展时继续观察，不打断健康连接。
        mediaBuffering(true);
        return;
      }
      _recoverPlayback(error: "缓冲超时", startup: !hasPlayed.value);
    });
  }

  /// 读取SC
  void getSuperChatMessage(int request) async {
    try {
      var sc =
          await site.liveSite.getSuperChatMessage(roomId: detail.value!.roomId);
      if (!_isCurrentRoomRequest(request)) return;
      superChats.addAll(sc);
    } catch (e) {
      if (!_isCurrentRoomRequest(request)) return;
      Log.logPrint(e);
      addSysMsg("SC读取失败");
    }
  }

  /// 移除掉已到期的SC
  void removeSuperChats() async {
    var now = DateTime.now().millisecondsSinceEpoch;
    superChats.value = superChats
        .where((x) => x.endTime.millisecondsSinceEpoch > now)
        .toList();
  }

  /// 添加历史记录
  void addHistory() {
    if (detail.value == null) {
      return;
    }
    var id = "${site.id}_$roomId";
    var history = DBService.instance.getHistory(id);
    if (history != null) {
      history.updateTime = DateTime.now();
    }
    history ??= History(
      id: id,
      roomId: roomId,
      siteId: site.id,
      userName: detail.value?.userName ?? "",
      face: detail.value?.userAvatar ?? "",
      updateTime: DateTime.now(),
    );

    DBService.instance.addOrUpdateHistory(history);
  }

  Timer? _followShortcutTimer;
  final officialEditorFocusRequest = 0.obs;
  final officialEditorExpanded = false.obs;
  final officialEditorEmojiOpen = false.obs;
  final officialEditorVisible = false.obs;
  final officialEditorFocused = false.obs;
  final officialSelfName = ''.obs;
  final _selfIdentity = SelfDanmakuIdentity();
  final _selfIdentityRevision = 0.obs;
  bool isSelfMessage(LiveMessage message) {
    _selfIdentityRevision.value;
    return _selfIdentity.matches(message);
  }
  void updateSelfIdentity(String? id, String? name) {
    final normalizedId = SelfDanmakuIdentity.validId(id);
    final normalizedName = name?.trim().isNotEmpty == true ? name!.trim()
        : normalizedId != null && normalizedId == _selfIdentity.userId ? _selfIdentity.userName : null;
    if(_selfIdentity.userId == normalizedId && _selfIdentity.userName == normalizedName) return;
    _selfIdentity.update(normalizedId,normalizedName);
    officialSelfName.value = normalizedName ?? '';
    _selfIdentityRevision.value++;
    chatRenderRevision.value++;
    messages.refresh(); // A receive can precede the HTTP/SDK acknowledgement.
    // O(active bullets), only on identity changes; never replay received messages.
    final canvas = danmakuController;
    if (canvas != null) {
      for (final item in [...canvas.scrollDanmaku, ...canvas.staticDanmaku]) {
        final message = item.content.extra;
        if (message is LiveMessage) item.updateSelfSend(isSelfMessage(message));
      }
    }
  }

  void _loadSelfChatNickname() {
    if (!Get.isRegistered<LocalStorageService>()) {
      officialSelfName.value = '';
      return;
    }
    officialSelfName.value = LocalStorageService.instance.getSelfChatNickname(site.id);
  }

  void updateOfficialSelfName(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    // A nickname change alone is not evidence of an account/UID change.
    updateSelfIdentity(_selfIdentity.userId,clean);
    if (Get.isRegistered<LocalStorageService>()) {
      unawaited(LocalStorageService.instance.setSelfChatNickname(site.id, clean));
    }
  }

  Uri get officialEditorRoomUri => SearchRoomUrl.homeUriFor(site.id)
      .replace(pathSegments: site.id == Constant.kBiliBili
          // Normal Bilibili URLs can be activity shells containing a room
          // iframe. Open the official desktop room itself with the same profile.
          ? ['blanc', detail.value?.roomId ?? roomId] : [roomId]);

  Future<WebViewEnvironment?>? get officialEditorEnvironment {
    final search = Get.isRegistered<AppSearchController>()
        ? Get.find<AppSearchController>() : null;
    return search?.selectedSite.value?.id == site.id
        ? search!.webViewEnvironment : null;
  }

  SearchLoginView? resolveDanmakuLoginView() {
    final search = Get.isRegistered<AppSearchController>()
        ? Get.find<AppSearchController>() : null;
    final view = search?.webViewController;
    if (search == null || view == null || search.selectedSite.value?.id != site.id) return null;
    final revision = search.webViewRevision.value;
    return (view: view, isCurrent: () => search.selectedSite.value?.id == site.id &&
      search.isCurrentWebView(view, revision));
  }

  @override
  Future<void> enterFullScreen() async {
    if (Platform.isAndroid) {
      officialEditorFocusRequest.value = 0;
    }
    await super.enterFullScreen();
  }

  @override
  Future<void> exitFull() async {
    await super.exitFull();
    if (Platform.isAndroid) {
      officialEditorFocusRequest.value = 0;
    }
  }

  Future<void> openDanmakuComposer() async {
    if ((!Platform.isWindows && !Platform.isAndroid) ||
        _roomClosed ||
        isClosed ||
        detail.value == null) return;
    officialEditorVisible.value = true;
    officialEditorFocusRequest.value++;
  }

  void _resetOfficialEditor() {
    officialEditorVisible.value = false;
    officialEditorFocused.value = false;
    officialEditorExpanded.value = false;
    officialEditorEmojiOpen.value = false;
    officialEditorFocusRequest.value = 0;
    updateSelfIdentity(null,null);
    _loadSelfChatNickname();
  }
  (Site, String, LiveRoomDetail)? _followShortcutRoom;

  void resetFollowShortcut() {
    _followShortcutTimer?.cancel();
    _followShortcutTimer = null;
    _followShortcutRoom = null;
  }

  void followByDoubleQ() {
    final currentDetail = detail.value;
    if (_roomClosed || isClosed || currentDetail == null || followed.value) {
      resetFollowShortcut();
      return;
    }
    final currentRoom = (site, roomId, currentDetail);
    final secondPress = _followShortcutTimer?.isActive == true &&
        _followShortcutRoom == currentRoom;
    resetFollowShortcut();
    if (secondPress) {
      followUser();
      if (followed.value) {
        SmartDialog.showToast('关注成功', displayTime: const Duration(seconds: 2));
      }
    } else {
      _followShortcutRoom = currentRoom;
      _followShortcutTimer = Timer(
          const Duration(milliseconds: 400), resetFollowShortcut);
    }
  }

  /// 关注用户
  void followUser() {
    if (detail.value == null) {
      return;
    }
    final followRoom = _followRoomId;
    final id = '${site.id}_$followRoom';
    DBService.instance.addFollow(
      FollowUser(
        id: id,
        roomId: followRoom,
        siteId: site.id,
        userName: detail.value?.userName ?? "",
        face: detail.value?.userAvatar ?? "",
        addTime: DateTime.now(),
      ),
    );
    followed.value = true;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
  }

  String get _followRoomId {
    final canonical = detail.value?.roomId;
    return site.id == Constant.kHuya && canonical != null &&
            RegExp(r'^[1-9][0-9]*$').hasMatch(canonical)
        ? canonical
        : roomId;
  }

  void _refreshFollowed() {
    final database = DBService.instance;
    final canonical = _followRoomId;
    followed.value = database.getFollowExist('${site.id}_$canonical') ||
        (canonical != roomId && database.getFollowExist('${site.id}_$roomId'));
  }

  /// 取消关注用户
  void removeFollowUser() async {
    if (detail.value == null) {
      return;
    }
    if (!await Utils.showAlertDialog("确定要取消关注该用户吗？", title: "取消关注")) {
      return;
    }

    final canonical = _followRoomId;
    final id = '${site.id}_$canonical';
    final database = DBService.instance;
    if (canonical == roomId) {
      await database.deleteFollow(id);
    } else {
      await database.deleteFollows([id, '${site.id}_$roomId']);
    }
    followed.value = false;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
  }

  bool _sharingRoom = false;

  Future<void> share() async {
    final room = detail.value;
    if (room == null) return;
    final url = Uri.tryParse(room.url.trim());
    if (url == null ||
        !['http', 'https'].contains(url.scheme) ||
        url.host.isEmpty) {
      SmartDialog.showToast("直播间链接无效，暂时无法分享");
      return;
    }
    if (_sharingRoom) return;
    _sharingRoom = true;
    try {
      final userName = room.userName.trim();
      final title = room.title.trim().isNotEmpty
          ? room.title.trim()
          : userName.isNotEmpty
              ? '$userName的直播间'
              : '${site.name}直播间';
      final shareText = '$title\n$url';

      if (defaultTargetPlatform == TargetPlatform.windows) {
        await Get.dialog<void>(RoomShareDialog(
          title: title,
          url: url.toString(),
          shareText: shareText,
          onSystemShare: () => _shareUsingWindowsNative(
            title: title,
            description: userName.isNotEmpty
                ? '${site.name} - $userName'
                : '${site.name}直播间',
            url: url,
            text: shareText,
          ),
        ));
        return;
      }
      await _shareUsingSystem(title, shareText);
    } finally {
      _sharingRoom = false;
    }
  }

  Future<void> _shareUsingWindowsNative({
    required String title,
    required String description,
    required Uri url,
    required String text,
  }) async {
    try {
      final result = await WindowsShareService.shareRoom(
        title: title,
        description: description,
        url: url,
        text: text,
      );
      Log.i(
        '[RoomShare] windows native share site=${site.id} '
        'status=${result.status.name} code=${result.code} '
        'hr=${result.hresult} dataRequested=${result.dataRequested} '
        'elevated=${result.elevated} cdpDisabled=${result.cdpDisabled}',
      );
      if (result.status == WindowsShareStatus.opened) {
        // ShowShareUIForWindow only opens the OS share panel; Windows does not
        // report whether a target app completed delivery to a recipient.
        return;
      }
      if (result.status == WindowsShareStatus.unsupported) {
        SmartDialog.showToast("当前系统不支持 Windows 原生分享");
        return;
      }
      SmartDialog.showToast("无法打开系统分享面板");
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("无法打开系统分享面板");
    }
  }

  Future<void> _shareUsingSystem(
    String title,
    String shareText,
  ) async {
    try {
      // Mobile platforms continue to use share_plus system share sheet.
      await SharePlus.instance.share(ShareParams(
        title: title,
        subject: title,
        text: shareText,
      ));
      // Opening a share sheet is not proof that the recipient received it.
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("无法打开系统分享，请尝试“复制链接”");
    }
  }

  void copyUrl() {
    if (detail.value == null) {
      return;
    }
    Utils.copyToClipboard(detail.value!.url);
    SmartDialog.showToast("已复制直播间链接");
  }

  /// 复制新生成的直播流
  void copyPlayUrl() async {
    // 未开播不复制
    if (!liveStatus.value || currentQuality < 0 || currentQuality >= qualites.length) {
      return;
    }
    var playUrl = await site.liveSite
        .getPlayUrls(detail: detail.value!, quality: qualites[currentQuality]);
    if (playUrl.urls.isEmpty) {
      SmartDialog.showToast("无法读取播放地址");
      return;
    }
    Utils.copyToClipboard(playUrl.urls.first);
    SmartDialog.showToast("已复制播放直链");
  }

  /// 底部打开播放器设置
  void showDanmuSettingsSheet() {
    Utils.showBottomSheet(
      title: "弹幕设置",
      child: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          DanmuSettingsView(
            danmakuController: danmakuController,
            onTapDanmuShield: () {
              Get.back();
              showDanmuShield();
            },
          ),
        ],
      ),
    );
  }

  /// 滚轮落在音量卡片上时直接调音量：卡片本身就是“音量控件区域”，
  /// 事件不再需要冒泡给画面层。
  void nudgeVolumeByWheel(double scrollDeltaY) {
    final settings = AppSettingsController.instance;
    final next = volumeAfterScroll(settings.playerVolume.value, scrollDeltaY);
    if (next != settings.playerVolume.value) {
      settings.setPlayerVolume(next);
      player.setVolume(next);
    }
    _restartVolumeSliderDismissTimer();
  }

  void _restartVolumeSliderDismissTimer() {
    _volumeSliderTimer?.cancel();
    _volumeSliderTimer = Timer(const Duration(milliseconds: 2500), () {
      SmartDialog.dismiss(status: SmartStatus.attach, tag: _volumeSliderTag);
    });
  }

  void showVolumeSlider(BuildContext targetContext) {
    _restartVolumeSliderDismissTimer();
    if (_volumeSliderOpen) return;
    _volumeSliderOpen = true;
    SmartDialog.showAttach(
      targetContext: targetContext,
      alignment: Alignment.topCenter,
      maskColor: const Color(0x00000000),
      tag: _volumeSliderTag,
      usePenetrate: true,
      useAnimation: false,
      onDismiss: () {
        _volumeSliderOpen = false;
        _volumeSliderTimer?.cancel();
      },
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Listener(
          // 滚轮只在卡片范围内生效，并顺延卡片自动隐藏。
          behavior: HitTestBehavior.opaque,
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) {
              return;
            }
            GestureBinding.instance.pointerSignalResolver.register(event,
                (signal) {
              if (signal is PointerScrollEvent) {
                nudgeVolumeByWheel(signal.scrollDelta.dy);
              }
            });
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: colors.surfaceContainerHigh,
              border: Border.all(color: colors.outlineVariant),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Obx(
              () => SizedBox(
                width: 208,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.volume_up_outlined,
                            size: 18, color: colors.onSurfaceVariant),
                        const SizedBox(width: 8),
                        Text('音量', style: TextStyle(color: colors.onSurface)),
                        const Spacer(),
                        Text(
                          '${AppSettingsController.instance.playerVolume.value.round()}%',
                          style: TextStyle(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape:
                            const RoundSliderThumbShape(enabledThumbRadius: 7),
                      ),
                      child: Slider(
                        min: 0,
                        max: 100,
                        value: AppSettingsController.instance.playerVolume.value,
                        onChanged: (newValue) {
                          player.setVolume(newValue);
                          AppSettingsController.instance
                              .setPlayerVolume(newValue);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void selectManualQuality(int index) {
    if (index < 0 || index >= qualites.length || !qualites[index].isAvailable) {
      return;
    }
    resetWindowsDropDegradation();
    _playback.waitingForNetwork = false;
    _playback.resetRecoveryBackoff();
    _qualityDowngradePolicy.reset();
    chatRenderRevision.value++;
    _nativeFpsCeiling = null;
    _nativeAutoSelection = false;
    _nativeDropGuard.reset();
    _resetMobileDropState();
    if (_strictDouyinQuality) {
      _loadPlayUrl(qualityIndex: index);
      return;
    }
    currentQuality = index;
    getPlayUrl();
  }

  void showQualitySheet() {
    Utils.showBottomSheet(
      title: "切换清晰度",
      child: RadioGroup(
        groupValue: currentQuality,
        onChanged: (e) {
          Get.back();
          selectManualQuality(e ?? 0);
        },
        child: ListView.builder(
          itemCount: qualites.length,
          itemBuilder: (_, i) {
            var item = qualites[i];
            return RadioListTile(
              value: i,
              title: Text(item.quality),
              enabled: item.isAvailable,
              subtitle: item.isAvailable ? null : const Text('平台未提供独立线路'),
            );
          },
        ),
      ),
    );
  }

  void showPlayUrlsSheet() {
    Utils.showBottomSheet(
      title: "切换线路",
      child: RadioGroup(
        groupValue: currentLineIndex,
        onChanged: (e) {
          Get.back();
          //currentLineIndex = i;
          //setPlayer();
          changePlayLine(e ?? 0);
        },
        child: ListView.builder(
          itemCount: playUrls.length,
          itemBuilder: (_, i) {
            return RadioListTile(
              value: i,
              title: Text("线路${i + 1}"),
              secondary: Text(
                playUrls[i].contains(".flv") ? "FLV" : "HLS",
              ),
            );
          },
        ),
      ),
    );
  }

  void showPlayerSettingsSheet() {
    Utils.showBottomSheet(
      title: "画面尺寸",
      child: Obx(
        () => RadioGroup(
          groupValue: AppSettingsController.instance.scaleMode.value,
          onChanged: (e) {
            AppSettingsController.instance.setScaleMode(e ?? 0);
            updateScaleMode();
          },
          child: ListView(
            padding: AppStyle.edgeInsetsV12,
            children: const [
              RadioListTile(
                value: 0,
                title: Text("适应"),
                visualDensity: VisualDensity.compact,
              ),
              RadioListTile(
                value: 1,
                title: Text("拉伸"),
                visualDensity: VisualDensity.compact,
              ),
              RadioListTile(
                value: 2,
                title: Text("铺满"),
                visualDensity: VisualDensity.compact,
              ),
              RadioListTile(
                value: 3,
                title: Text("16:9"),
                visualDensity: VisualDensity.compact,
              ),
              RadioListTile(
                value: 4,
                title: Text("4:3"),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void showDanmuShield() {
    TextEditingController keywordController = TextEditingController();
    TextEditingController userController = TextEditingController();

    void addKeyword() {
      final raw = keywordController.text.trim();
      final error = DanmakuFilter.validateRule(raw);
      if (error != null) {
        SmartDialog.showToast(error);
        return;
      }

      AppSettingsController.instance.addShieldList(raw);
      keywordController.text = "";
    }

    void addBlockedUser() {
      final user = userController.text.trim();
      if (user.isEmpty) {
        SmartDialog.showToast("请输入用户名");
        return;
      }
      AppSettingsController.instance.addShieldUser(user);
      userController.text = "";
    }

    Utils.showBottomSheet(
      title: "弹幕屏蔽",
      child: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          Obx(
            () => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text("刷屏重复弹幕合并"),
              subtitle: Text(
                "${AppSettingsController.instance.danmuMergeWindowSeconds.value}秒内重复弹幕折叠显示",
              ),
              value: AppSettingsController.instance.danmuMergeDuplicate.value,
              onChanged: AppSettingsController.instance.setDanmuMergeDuplicate,
            ),
          ),
          AppStyle.vGap8,
          TextField(
            controller: keywordController,
            decoration: InputDecoration(
              contentPadding: AppStyle.edgeInsetsH12,
              border: const OutlineInputBorder(),
              hintText: "关键词或 /正则/ /正则/i",
              suffixIcon: TextButton.icon(
                onPressed: addKeyword,
                icon: const Icon(Icons.add),
                label: const Text("添加"),
              ),
            ),
            onSubmitted: (e) {
              addKeyword();
            },
          ),
          AppStyle.vGap12,
          Obx(
            () => Text(
              "已添加${AppSettingsController.instance.shieldList.length}个关键词（点击移除）",
              style: Get.textTheme.titleSmall,
            ),
          ),
          AppStyle.vGap12,
          Obx(
            () => Wrap(
              runSpacing: 12,
              spacing: 12,
              children: AppSettingsController.instance.shieldList
                  .map(
                    (item) => InkWell(
                      borderRadius: AppStyle.radius24,
                      onTap: () {
                        AppSettingsController.instance.removeShieldList(item);
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: Get.theme.colorScheme.outline,
                          ),
                          borderRadius: AppStyle.radius24,
                        ),
                        padding: AppStyle.edgeInsetsH12.copyWith(
                          top: 4,
                          bottom: 4,
                        ),
                        child: Text(
                          item,
                          style: Get.textTheme.bodyMedium,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          AppStyle.vGap24,
          TextField(
            controller: userController,
            decoration: InputDecoration(
              contentPadding: AppStyle.edgeInsetsH12,
              border: const OutlineInputBorder(),
              hintText: "输入要屏蔽的用户名",
              suffixIcon: TextButton.icon(
                onPressed: addBlockedUser,
                icon: const Icon(Icons.person_off_outlined),
                label: const Text("屏蔽"),
              ),
            ),
            onSubmitted: (e) {
              addBlockedUser();
            },
          ),
          AppStyle.vGap12,
          Obx(
            () => Text(
              "已屏蔽${AppSettingsController.instance.shieldUserList.length}个用户（点击移除）",
              style: Get.textTheme.titleSmall,
            ),
          ),
          AppStyle.vGap12,
          Obx(
            () => Wrap(
              runSpacing: 12,
              spacing: 12,
              children: AppSettingsController.instance.shieldUserList
                  .map(
                    (item) => InkWell(
                      borderRadius: AppStyle.radius24,
                      onTap: () {
                        AppSettingsController.instance.removeShieldUser(item);
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: Get.theme.colorScheme.outline,
                          ),
                          borderRadius: AppStyle.radius24,
                        ),
                        padding: AppStyle.edgeInsetsH12.copyWith(
                          top: 4,
                          bottom: 4,
                        ),
                        child: Text(
                          item,
                          style: Get.textTheme.bodyMedium,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }

  void showFollowUserSheet() {
    final isMobile = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    Utils.showBottomSheet(
      title: "关注列表",
      child: FullscreenFollowPanel(
        controller: this,
        fromLeft: false,
        isMobile: isMobile,
        showHeader: false,
        onSelectRoom: (site, roomId) {
          Get.back();
          resetRoom(site, roomId);
        },
      ),
    );
  }

  void showAutoExitSheet() {
    if (AppSettingsController.instance.autoExitEnable.value &&
        !delayAutoExit.value) {
      SmartDialog.showToast("已设置了全局定时关闭");
      return;
    }
    Utils.showBottomSheet(
      title: "定时关闭",
      child: ListView(
        children: [
          Obx(
            () => SwitchListTile(
              title: Text(
                "启用定时关闭",
                style: Get.textTheme.titleMedium,
              ),
              value: autoExitEnable.value,
              onChanged: (e) {
                autoExitEnable.value = e;

                setAutoExit();
                //controller.setAutoExitEnable(e);
              },
            ),
          ),
          Obx(
            () => ListTile(
              enabled: autoExitEnable.value,
              title: Text(
                "自动关闭时间：${autoExitMinutes.value ~/ 60}小时${autoExitMinutes.value % 60}分钟",
                style: Get.textTheme.titleMedium,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                var value = await showTimePicker(
                  context: Get.context!,
                  initialTime: TimeOfDay(
                    hour: autoExitMinutes.value ~/ 60,
                    minute: autoExitMinutes.value % 60,
                  ),
                  initialEntryMode: TimePickerEntryMode.inputOnly,
                  builder: (_, child) {
                    return MediaQuery(
                      data: Get.mediaQuery.copyWith(
                        alwaysUse24HourFormat: true,
                      ),
                      child: child!,
                    );
                  },
                );
                if (value == null || (value.hour == 0 && value.minute == 0)) {
                  return;
                }
                var duration =
                    Duration(hours: value.hour, minutes: value.minute);
                autoExitMinutes.value = duration.inMinutes;
                AppSettingsController.instance
                    .setRoomAutoExitDuration(autoExitMinutes.value);
                //setAutoExitDuration(duration.inMinutes);
                setAutoExit();
              },
            ),
          ),
        ],
      ),
    );
  }

  void openNaviteAPP() async {
    var naviteUrl = "";
    var webUrl = "";
    if (site.id == Constant.kBiliBili) {
      naviteUrl = "bilibili://live/${detail.value?.roomId}";
      webUrl = "https://live.bilibili.com/${detail.value?.roomId}";
    } else if (site.id == Constant.kDouyin) {
      final args = detail.value?.danmakuData;
      webUrl = "https://live.douyin.com/${args is DouyinDanmakuArgs ? args.webRid : detail.value?.roomId ?? roomId}";
      // Offline details deliberately skip chat/session initialization. Their web
      // room URL remains usable even when no native live-session ID exists.
      naviteUrl = args is DouyinDanmakuArgs
          ? "snssdk1128://webcast_room?room_id=${args.roomId}" : webUrl;
    } else if (site.id == Constant.kHuya) {
      final args = detail.value?.danmakuData;
      webUrl = "https://www.huya.com/${detail.value?.roomId ?? roomId}";
      naviteUrl = args is HuyaDanmakuArgs
          ? "yykiwi://homepage/index.html?banneraction=https%3A%2F%2Fdiy-front.cdn.huya.com%2Fzt%2Ffrontpage%2Fcc%2Fupdate.html%3Fhyaction%3Dlive%26channelid%3D${args.subSid}%26subid%3D${args.subSid}%26liveuid%3D${args.subSid}%26screentype%3D1%26sourcetype%3D0%26fromapp%3Dhuya_wap%252Fclick%252Fopen_app_guide%26&fromapp=huya_wap/click/open_app_guide"
          : webUrl;
    } else if (site.id == Constant.kDouyu) {
      naviteUrl =
          "douyulink://?type=90001&schemeUrl=douyuapp%3A%2F%2Froom%3FliveType%3D0%26rid%3D${detail.value?.roomId}";
      webUrl = "https://www.douyu.com/${detail.value?.roomId}";
    }
    try {
      await launchUrlString(naviteUrl, mode: LaunchMode.externalApplication);
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("无法打开APP，将使用浏览器打开");
      await launchUrlString(webUrl, mode: LaunchMode.externalApplication);
    }
  }

  void resetRoom(Site site, String roomId, {String initialCover = ''}) async {
    closeFollowDrawer();
    resetFollowShortcut();
    if (this.site == site && this.roomId == roomId) {
      if (initialCover.isNotEmpty && rxInitialCover.value != initialCover) {
        rxInitialCover.value = initialCover;
      }
      return;
    }
    _resetOfficialEditor();

    final request = ++_roomRequest;
    _liveDurationTimer?.cancel();
    _liveDurationTimer = null;
    playbackDiagnostics?.reset();
    _nativeDropGuard.reset();
    _windowsDropGuard.reset();
    _resetMobileDropState();
    _lastDouyinShadowSwitchAt = null;
    _routeSwitchFadeTimer?.cancel();
    _routeSwitchFadeTimer = null;
    routeSwitchFading.value = false;
    _pendingForegroundRecovery = false;
    _isBackgroundAudioSession = false;
    unawaited(_stopAndroidBackgroundPlaybackService());
    _qualityDowngradePolicy.reset();
    resetWindowsDropDegradation();
    _lineWatch.stop();
    _playback.advance();
    _nativePlaybackEvents?.reset();
    _sessionHadPlayback = false;
    _recoveryStableStart = null;
    _emoticons?.dispose();
    _emoticons = null;
    // The next identity must never expose the previous canonical send target
    // while player.stop() or the new detail request is still pending.
    firstFrameRendered.value = false;
    detail.value = null;
    rxInitialCover.value = initialCover;
    isVertical.value = site.id == Constant.kDouyin;
    rxSite.value = site;
    rxRoomId.value = roomId;

    // 清除全部消息
    _stopDanmaku();
    _danmakuFilter.resetDeduplication();
    _danmakuThrottle.reset();
    _resetCatchupRate();
    chatWidgetCache.clear();
    chatRenderRevision.value++;
    messages.clear();
    superChats.clear();
    danmakuController?.clear();

    // loadData creates a new source after the native player has stopped.

    // 停止播放
    await _playback.settled;
    if (!_isCurrentRoomRequest(request)) return;
    await player.stop();
    if (!_isCurrentRoomRequest(request)) return;

    // 刷新信息
    loadData(reusePrefetch: true);
  }

  void copyErrorDetail() {
    Utils.copyToClipboard('''直播平台：${rxSite.value.name}
房间号：${rxRoomId.value}
错误信息：
${error?.toString()}
----------------
${errorStackTrace ?? ''}''');
    SmartDialog.showToast("已复制错误信息");
  }

  @override
  bool get isBackgroundForWakelock => isBackground;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.paused) {
      Log.d("进入后台");
      //进入后台，关闭弹幕
      danmakuController?.clear();
      isBackground = true;
      _liveLagBaseline = null;
      _previousLagSample = null;
      final settings = AppSettingsController.instance;
      _isBackgroundAudioSession = !settings.playerAutoPause.value &&
          !isInsidePip &&
          liveStatus.value &&
          (audioOnlyMode.value || hasPlayed.value);
      if (_isBackgroundAudioSession) {
        unawaited(_startAndroidBackgroundPlaybackService());
      } else {
        _nativePlaybackEvents?.setPaused(true);
        _playback.cancelWatchdogs();
      }
      if (!settings.playerAutoPause.value &&
          settings.backgroundAudioOnly.value &&
          !isInsidePip &&
          !audioOnlyMode.value &&
          liveStatus.value) {
        _backgroundAudioDowngraded = true;
        unawaited(setVideoTrackEnabled(false));
      }
      if (settings.backgroundPauseDanmaku.value &&
          !isInsidePip &&
          liveStatus.value) {
        _backgroundDanmakuPaused = true;
        _stopDanmaku();
      }
      syncWakelock();
    } else
    //返回前台
    if (state == AppLifecycleState.resumed) {
      Log.d("返回前台");
      final wasBackground = isBackground;
      isBackground = false;
      _isBackgroundAudioSession = false;
      _nativePlaybackEvents?.setPaused(false);
      unawaited(_stopAndroidBackgroundPlaybackService());
      if (_backgroundAudioDowngraded) {
        _backgroundAudioDowngraded = false;
        if (!audioOnlyMode.value) {
          unawaited(setVideoTrackEnabled(true));
        }
      }
      if (_backgroundDanmakuPaused) {
        _backgroundDanmakuPaused = false;
        if (liveStatus.value && detail.value != null) {
          _reconnectDanmaku();
        }
      }
      if (wasBackground && playUrls.isNotEmpty) {
        final shouldRecover = _pendingForegroundRecovery ||
            (!AppSettingsController.instance.playerAutoPause.value &&
                (player.state.completed ||
                    (!player.state.playing && !player.state.buffering)));
        _pendingForegroundRecovery = false;
        if (shouldRecover && !_roomClosed && !roomOffline.value) {
          _playback.waitingForNetwork = false;
          _recoverPlayback(error: '切回前台恢复播放', immediate: true);
        } else if (player.state.buffering) {
          mediaBuffering(true);
        }
      } else {
        _pendingForegroundRecovery = false;
      }
      syncWakelock();
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    if (_roomClosed) return;
    if (messages.length > 80) {
      // ignore: invalid_use_of_protected_member
      final raw = messages.value;
      raw.removeRange(0, raw.length - 80);
      messages.refresh();
    }
    if (isBackground || !showDanmakuState.value) {
      danmakuController?.clear();
    }
  }

  // 用于启动开播时长计算和更新的函数
  void startLiveDurationTimer() {
    // 如果不是直播状态或者 showTime 为空，则不启动定时器
    if (!(detail.value?.status ?? false) || detail.value?.showTime == null) {
      liveDuration.value = "00:00:00"; // 未开播时显示 00:00:00
      _liveDurationTimer?.cancel();
      return;
    }

    try {
      int startTimeStamp = int.parse(detail.value!.showTime!);
      // 取消之前的定时器
      _liveDurationTimer?.cancel();
      // 创建新的定时器，每秒更新一次
      _liveDurationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        int currentTimeStamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        int durationInSeconds = currentTimeStamp - startTimeStamp;

        int hours = durationInSeconds ~/ 3600;
        int minutes = (durationInSeconds % 3600) ~/ 60;
        int seconds = durationInSeconds % 60;

        String formattedDuration =
            '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
        liveDuration.value = formattedDuration;
      });
    } catch (e) {
      liveDuration.value = "--:--:--"; // 错误时显示 --:--:--
    }
  }

  @override
  void disposeStream() {
    _playback.cancelWatchdogs();
    _routeSwitchFadeTimer?.cancel();
    _routeSwitchFadeTimer = null;
    super.disposeStream();
  }

  @override
  void onClose() async {
    try {
      resetFollowShortcut();
      _resetOfficialEditor();
      _roomClosed = true;
      activeControllers.remove(this);
      _isBackgroundAudioSession = false;
      _pendingForegroundRecovery = false;
      unawaited(_stopAndroidBackgroundPlaybackService());
      _showDanmakuWorker?.dispose();
      _showDanmakuWorker = null;
      unawaited(_networkSubscription?.cancel());
      _networkSubscription = null;
      _nativePlaybackEvents?.dispose();
      _nativePlaybackEvents = null;
      _lineWatch.stop();
      disposeStream();
      _emoticons?.dispose();
      _emoticons = null;
      ++_roomRequest;
      _playback.advance();
      try {
        unawaited(SmartDialog.dismiss(status: SmartStatus.loading)
            .catchError((Object _) {}));
        if (_volumeSliderOpen) {
          unawaited(SmartDialog.dismiss(
                  status: SmartStatus.attach, tag: _volumeSliderTag)
              .catchError((Object _) {}));
        }
      } catch (_) {}
      _volumeSliderTimer?.cancel();
      WidgetsBinding.instance.removeObserver(this);
      scrollController.removeListener(scrollListener);
      scrollController.dispose();
      autoExitTimer?.cancel();
      _autoExitFallbackTimer?.cancel();

      _stopDanmaku();
      _danmakuFilter.resetDeduplication();
      _danmakuThrottle.reset();
      _liveCatchup.reset();
      _qualityDowngradePolicy.reset();
      _appliedPlaybackRate = 1.0;
      chatWidgetCache.clear();
      unawaited(PlaybackRouteHistory.instance.flushPersistence());
      danmakuController = null;
      _liveDurationTimer?.cancel(); // 页面关闭时取消定时器
      _liveDurationTimer = null;
      try {
        await _playback.settled.timeout(const Duration(seconds: 2));
      } catch (_) {}
    } finally {
      super.onClose();
    }
  }

  Future<void> shutdownForAppExit() async {
    if (_roomClosed) return;
    _roomClosed = true;
    activeControllers.remove(this);
    _stopDanmaku();
    disposeStream();
    if (hasInitializedPlayer) {
      try {
        await player.stop().catchError((Object _) {});
      } catch (_) {}
    }
  }
}
