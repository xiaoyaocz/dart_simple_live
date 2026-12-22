import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:auto_orientation_v2/auto_orientation_v2.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/modules/iptv/parser/aggregated_channel.dart';
import 'package:simple_live_app/modules/live_room/player/player_controller.dart'
    show
        PlayerFullscreenOrientationPolicy,
        resolvePlayerFullscreenOrientationPolicy,
        shouldRequestAndroidPlayerLandscape,
        shouldUseAndroidPhoneOrientationPolicy;
import 'package:simple_live_app/services/iptv_line_probe.dart';
import 'package:simple_live_app/services/iptv_service.dart';
import 'package:simple_live_app/services/mpv_options_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// Windows 全屏窗口 chrome 处理通道，原生实现与普通直播间 player_controller 共用：
/// 最大化窗口直接 setFullScreen 会残留最大化样式与边框，导致全屏出现空边，
/// 必须由原生剥掉 WS_CAPTION/WS_THICKFRAME/WS_MAXIMIZE 并触发 FRAMECHANGED。
const _windowsChromeChannel = MethodChannel('simple_live/windows_chrome');

class IptvPlayerController extends GetxController {
  late final List<AggregatedChannel> channels;
  int currentIndex;
  int currentLineIndex = 0;

  late final Player player;
  late final VideoController videoController;

  final currentTitle = "".obs;
  final controlsVisible = true.obs;
  final isFullScreen = false.obs;
  final currentVolume = 100.0.obs;
  /// 响应式播放状态，驱动按钮图标切换
  final isPlaying = false.obs;

  Timer? _hideTimer;
  Timer? _bufferingTimer;

  /// 进入全屏前窗口是否处于最大化，退出全屏时按此恢复
  bool _windowMaximizedBeforeFullScreen = false;

  final DeviceInfoPlugin deviceInfo = DeviceInfoPlugin();

  /// 当前频道内已确认失败的线路 URL，自动换线时跳过
  final Set<String> _failedLineUrls = <String>{};
  /// 当前线路上因缓冲触发的重载次数，缓冲恢复后清零
  int _bufferReloadCount = 0;
  /// 最近一次实际打开的播放地址
  String _openedUrl = "";
  /// 最近一次调用 player.open 的时间，用于丢弃换线后旧线路迟到的错误事件
  DateTime _openedAt = DateTime.fromMillisecondsSinceEpoch(0);
  /// 换线后忽略迟到错误事件的宽限期
  static const Duration _errorGrace = Duration(milliseconds: 500);

  IptvPlayerController() : currentIndex = 0;

  @override
  void onInit() {
    final args = Get.arguments as Map<String, dynamic>;
    channels = args["channels"] as List<AggregatedChannel>;
    currentIndex = args["index"] as int;

    player = Player(configuration: const PlayerConfiguration(title: "Simple Live IPTV"));
    videoController = VideoController(
      player,
      configuration: MpvOptionsService.videoControllerConfiguration(),
    );
    _setup();
    super.onInit();
  }

  Future<void> _setup() async {
    await MpvOptionsService.applyToPlayer(player);
    player.stream.error.listen((msg) {
      Log.w("IPTV播放失败: $msg");
      // 刚 open 新地址时，旧线路可能还有迟到的错误事件，宽限期内忽略，避免误切新线路
      if (DateTime.now().difference(_openedAt) < _errorGrace) {
        Log.w("忽略换线宽限期内的迟到错误");
        return;
      }
      _autoSwitchOnFailure("播放失败");
    });
    player.stream.volume.listen((v) => currentVolume.value = v);
    // 同步播放器播放状态到响应式变量
    player.stream.playing.listen((v) => isPlaying.value = v);
    // 监听缓冲状态：超8秒先重载当前线路，重载后仍在缓冲则自动换线
    player.stream.buffering.listen((buffering) {
      _bufferingTimer?.cancel();
      if (buffering) {
        // 绑定当前打开地址：定时器触发时若已换线则忽略旧线路遗留状态
        final openedUrl = _openedUrl;
        _bufferingTimer = Timer(
          const Duration(seconds: 8),
          () => _onBufferingTimeout(openedUrl),
        );
      } else {
        // 缓冲恢复，当前线路恢复正常
        _bufferReloadCount = 0;
      }
    });
    play(currentIndex);
    showControls();
  }

  AggregatedChannel get currentChannel => channels[currentIndex];
  IptvLine get currentLine => currentChannel.lines[currentLineIndex];

  /// 播放指定频道，优先命中上次手动选择的线路源
  void play(int index) {
    if (index < 0 || index >= channels.length) return;
    currentIndex = index;
    currentLineIndex = _initialLineIndex();
    _failedLineUrls.clear();
    _bufferReloadCount = 0;
    currentTitle.value = currentChannel.name;
    _bufferingTimer?.cancel();
    _openUrl(currentLine.url);
    showControls();
  }

  /// 统一打开线路并记录打开时间：错误事件在 [_errorGrace] 宽限期内视为旧线路迟到事件
  void _openUrl(String url) {
    _openedUrl = url;
    _openedAt = DateTime.now();
    player.open(Media(url), play: true);
  }

  /// 当前频道线路探测状态（播放页线路列表用）：0=检测中 1绿 2黄 3红
  final lineStatus = <String, int>{}.obs;
  /// 当前频道线路探测进行中
  final probing = false.obs;
  bool _probeCancelled = false;
  Dio? _probeDio;

  /// 线路排序权重：优先本次探测结果，其次最近已知状态；绿0 黄1 红或其他2
  int lineRank(String url) {
    final s = lineStatus[url] ??
        IptvService.instance.lastKnownLineInfo(url)?.status ??
        0;
    return switch (s) { 1 => 0, 2 => 1, _ => 2 };
  }

  /// 展示用状态：本次探测结果优先，回退最近已知
  int? displayStatus(String url) {
    final s = lineStatus[url];
    if (s != null && s > 0) return s;
    return IptvService.instance.lastKnownLineInfo(url)?.status;
  }

  /// 重新探测当前频道全部线路：忽略缓存强制刷新，结果实时更新并落盘
  Future<void> probeCurrentChannelLines() async {
    if (probing.value) return;
    _probeCancelled = false;
    probing.value = true;
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ));
    _probeDio = dio;
    final urls = <String>[];
    final seen = <String>{};
    for (final l in currentChannel.lines) {
      if (seen.add(l.url)) {
        urls.add(l.url);
        lineStatus[l.url] = 0;
      }
    }
    const concurrency = 10;
    for (var i = 0; i < urls.length; i += concurrency) {
      if (_probeCancelled) break;
      final batch = urls.skip(i).take(concurrency).toList();
      await Future.wait(batch.map((url) async {
        // 真实可播性探测：HTTP 错误码、200 非视频、m3u8 分片断流都会判红
        final result = await IptvLineProbe.probe(dio, url);
        _recordProbe(url, result.status, result.latencyMs);
      }));
    }
    probing.value = false;
    dio.close();
    if (_probeDio == dio) _probeDio = null;
  }

  void _recordProbe(String url, int status, int latencyMs) {
    if (_probeCancelled) return;
    lineStatus[url] = status;
    IptvService.instance.cacheLineStatus(url, status, latencyMs: latencyMs);
  }

  /// 频道起播线路自动寻优：上次手动选择的源优先；该源线路探测为红时改选
  /// 探测连通最快的线路，其次连通慢的线路；无探测结果时维持原优先级
  int _initialLineIndex() {
    final lines = currentChannel.lines;
    if (lines.isEmpty) return 0;
    final preferred = IptvService.instance.preferredLineSource;
    final preferredIndex = preferred.isEmpty
        ? -1
        : lines.indexWhere((e) => e.sourceName == preferred);
    if (preferredIndex >= 0 &&
        (IptvService.instance.freshLineStatus(lines[preferredIndex].url) ?? 1) != 3) {
      return preferredIndex;
    }
    final green = lines.indexWhere(
        (e) => IptvService.instance.freshLineStatus(e.url) == 1);
    if (green >= 0) return green;
    final yellow = lines.indexWhere(
        (e) => IptvService.instance.freshLineStatus(e.url) == 2);
    if (yellow >= 0) return yellow;
    return preferredIndex >= 0 ? preferredIndex : 0;
  }

  /// 切换当前频道的线路，无缝切换播放地址
  void switchLine(int lineIndex) {
    if (lineIndex < 0 || lineIndex >= currentChannel.lines.length) return;
    currentLineIndex = lineIndex;
    // 手动选择的线路视为全新开始，并记忆该源偏好
    _failedLineUrls.clear();
    _bufferReloadCount = 0;
    _bufferingTimer?.cancel();
    IptvService.instance.setPreferredLineSource(currentLine.sourceName);
    _openUrl(currentLine.url);
    SmartDialog.showToast("已切换到 ${currentLine.sourceName} 线路");
  }

  /// 重新加载当前线路，解决临时卡顿问题
  void reloadCurrent() {
    _bufferingTimer?.cancel();
    _openUrl(currentLine.url);
    showControls();
  }

  /// 缓冲超时：先重载当前线路一次，仍缓冲则判定线路不稳定并自动换线
  void _onBufferingTimeout(String timerUrl) {
    // 定时器绑定的是发起时的线路，若期间已换线/重载则忽略旧线路遗留状态
    if (timerUrl != _openedUrl) return;
    if (_bufferReloadCount < 1) {
      _bufferReloadCount++;
      reloadCurrent();
    } else {
      _autoSwitchOnFailure("线路缓冲超时");
    }
  }

  /// 当前线路不可用时自动切换到本频道下一条未失败的线路，全部失败才提示
  void _autoSwitchOnFailure(String reason) {
    if (_openedUrl != currentLine.url) return;
    final lines = currentChannel.lines;
    var next = currentLineIndex + 1;
    while (next < lines.length && _failedLineUrls.contains(lines[next].url)) {
      next++;
    }
    if (next >= lines.length) {
      SmartDialog.showToast("$reason，本频道其余线路均不可用，可稍后重试或切换频道");
      return;
    }
    Log.w("IPTV自动换线: $reason，切到 ${lines[next].sourceName}");
    _failedLineUrls.add(currentLine.url);
    currentLineIndex = next;
    _bufferReloadCount = 0;
    _bufferingTimer?.cancel();
    _openUrl(currentLine.url);
    SmartDialog.showToast("$reason，已自动切换到 ${currentLine.sourceName} 线路");
  }

  void switchChannel(int delta) => play(currentIndex + delta);

  void togglePlayPause() {
    if (player.state.playing) {
      player.pause();
    } else {
      player.play();
    }
  }

  void setVolume(double value) {
    currentVolume.value = value;
    player.setVolume(value);
  }

  /// 音量上限：跟随设置页「音量增强」开关（开=300 软件增益，关=100），
  /// 与主播放器共用 PlayerVolumePolicy；mpv 侧 volume-max=300 已在初始化时应用
  double get volumeLimit =>
      AppSettingsController.instance.volumeBoostEnable.value
          ? PlayerVolumePolicy.maxVolume
          : PlayerVolumePolicy.baseVolume;

  void toggleControls() {
    if (controlsVisible.value) {
      hideControls();
    } else {
      showControls();
    }
  }

  void showControls() {
    controlsVisible.value = true;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 5), () => controlsVisible.value = false);
  }

  void hideControls() {
    controlsVisible.value = false;
    _hideTimer?.cancel();
  }

  /// 双击切换全屏
  Future<void> onDoubleTap() async {
    if (Platform.isAndroid || Platform.isIOS) {
      if (isFullScreen.value) {
        await exitMobileFullScreen();
      } else {
        await enterMobileFullScreen();
      }
      return;
    }
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (isFullScreen.value) {
        await exitFullScreenWindow();
      } else {
        await enterFullScreenWindow();
      }
    }
  }

  /// 移动端进入全屏：隐藏系统栏，按「全屏方向」设置决定是否请求横屏。
  /// 方向策略与普通直播间共用同一套判定（智能/强制横屏/跟随系统）。
  Future<void> enterMobileFullScreen() async {
    isFullScreen.value = true;
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: [],
    );
    if (_isVerticalVideo) {
      return;
    }
    if (Platform.isAndroid && !_shouldRequestAndroidLandscape()) {
      return;
    }
    await _setLandscapeOrientation();
  }

  /// 移动端退出全屏：恢复系统栏与方向策略
  Future<void> exitMobileFullScreen() async {
    isFullScreen.value = false;
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    await _resetPreferredOrientation();
    await Future.delayed(const Duration(milliseconds: 32));
  }

  /// 是否竖屏视频；宽高未知时按横屏处理，IPTV 绝大多数为横屏频道
  bool get _isVerticalVideo {
    final width = player.state.width;
    final height = player.state.height;
    return width != null && height != null && height > width;
  }

  PlayerFullscreenOrientationPolicy get _orientationPolicy =>
      resolvePlayerFullscreenOrientationPolicy(
        AppSettingsController.instance.fullscreenOrientation.value,
      );

  bool _shouldRequestAndroidLandscape() {
    return shouldRequestAndroidPlayerLandscape(
      policy: _orientationPolicy,
      isVerticalVideo: _isVerticalVideo,
      isExternalWindow: false,
      isCompactDisplay: _shouldUseAndroidPhoneOrientationPolicy(),
    );
  }

  bool _shouldUseAndroidPhoneOrientationPolicy() {
    final context = Get.context;
    final display = context == null ? null : View.maybeOf(context)?.display;
    final fallbackViews = WidgetsBinding.instance.platformDispatcher.views;
    final resolvedDisplay =
        display ?? (fallbackViews.isEmpty ? null : fallbackViews.first.display);
    if (resolvedDisplay == null) {
      return false;
    }
    return shouldUseAndroidPhoneOrientationPolicy(
      displayWidth: resolvedDisplay.size.width,
      displayHeight: resolvedDisplay.size.height,
      devicePixelRatio: resolvedDisplay.devicePixelRatio,
    );
  }

  bool _shouldForcePortraitOnExit() {
    return _orientationPolicy != PlayerFullscreenOrientationPolicy.system &&
        _shouldUseAndroidPhoneOrientationPolicy();
  }

  /// 设置横屏
  Future<void> _setLandscapeOrientation() async {
    if (Platform.isIOS && await _beforeIOS16()) {
      AutoOrientation.landscapeAutoMode();
      return;
    }
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  /// 退出全屏后复原方向策略：小屏手机回竖屏，其余交还系统
  Future<void> _resetPreferredOrientation() async {
    if (Platform.isIOS) {
      if (await _beforeIOS16()) {
        AutoOrientation.portraitAutoMode();
        return;
      }
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      return;
    }
    if (Platform.isAndroid && _shouldForcePortraitOnExit()) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      return;
    }
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  /// 是否是IOS16以下
  Future<bool> _beforeIOS16() async {
    if (!Platform.isIOS) {
      return false;
    }
    var info = await deviceInfo.iosInfo;
    var version = info.systemVersion;
    var versionInt = int.tryParse(version.split('.').first) ?? 0;
    return versionInt < 16;
  }

  /// 进入全屏。与普通直播间 player_controller 相同的 Windows 序列：
  /// 最大化窗口裸调 setFullScreen 会残留边框样式出现空边，需要原生 chrome
  /// 剥样式 + 全屏状态等待 + 进入后的延迟兜底重刷；退出时恢复最大化。
  Future<void> enterFullScreenWindow() async {
    isFullScreen.value = true;
    _windowMaximizedBeforeFullScreen = await windowManager.isMaximized();
    await _applyWindowsFullScreenChrome();
    await windowManager.setFullScreen(true);
    await _waitForWindowsFullScreenState(true);
    await _applyWindowsFullScreenChrome();
    unawaited(
      Future.delayed(const Duration(milliseconds: 900), () async {
        if (!isFullScreen.value) {
          return;
        }
        await _applyWindowsFullScreenChrome();
      }),
    );
  }

  /// 退出全屏：原生 restore 按进入全屏前的窗口放置复原（最大化态或原尺寸原位置）。
  /// 此处严禁 setSize：会把 Windows 的还原边界污染成全屏大小，导致之后取消
  /// 最大化回不到最大化前的尺寸；仅在非最大化路径轻推一次刷新视频表面。
  Future<void> exitFullScreenWindow() async {
    isFullScreen.value = false;
    await windowManager.setFullScreen(false);
    await _waitForWindowsFullScreenState(false);
    await _restoreWindowsWindowChrome();
    if (_windowMaximizedBeforeFullScreen) {
      if (!(await windowManager.isMaximized())) {
        await windowManager.maximize();
      }
      await _waitForWindowMaximizedState(true);
    } else {
      await _refreshWindowsWindowBounds();
    }
    _windowMaximizedBeforeFullScreen = false;
  }

  Future<void> _waitForWindowsFullScreenState(bool value) async {
    if (!Platform.isWindows) {
      await Future.delayed(const Duration(milliseconds: 16));
      return;
    }
    final deadline = DateTime.now().add(const Duration(milliseconds: 800));
    while (DateTime.now().isBefore(deadline)) {
      if (await windowManager.isFullScreen() == value) {
        return;
      }
      await Future.delayed(const Duration(milliseconds: 16));
    }
  }

  Future<void> _waitForWindowMaximizedState(bool value) async {
    if (!Platform.isWindows) {
      return;
    }
    final deadline = DateTime.now().add(const Duration(milliseconds: 600));
    while (DateTime.now().isBefore(deadline)) {
      if (await windowManager.isMaximized() == value) {
        return;
      }
      await Future.delayed(const Duration(milliseconds: 16));
    }
  }

  /// 尺寸 +1 再复原，强制窗口与视频表面按新尺寸重排，消除残留空边
  Future<void> _refreshWindowsWindowBounds() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      final size = await windowManager.getSize();
      if (size.width <= 1 || size.height <= 1) {
        return;
      }
      await windowManager.setSize(Size(size.width + 1, size.height + 1));
      await windowManager.setSize(size);
    } catch (e) {
      Log.logPrint(e);
    }
  }

  Future<void> _applyWindowsFullScreenChrome() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _windowsChromeChannel.invokeMethod<void>('apply');
    } catch (e) {
      Log.logPrint(e);
    }
  }

  Future<void> _restoreWindowsWindowChrome() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _windowsChromeChannel.invokeMethod<void>('restore');
    } catch (e) {
      Log.logPrint(e);
    }
  }

  void onLongPress() {
    SmartDialog.showToast("快捷入口");
  }

  @override
  void onClose() {
    _hideTimer?.cancel();
    _bufferingTimer?.cancel();
    _probeCancelled = true;
    _probeDio?.close();
    _probeDio = null;
    player.dispose();
    if (isFullScreen.value) {
      // 页面在全屏状态被关闭时也要复原窗口/系统栏状态，异步收尾
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        unawaited(exitFullScreenWindow());
      } else {
        unawaited(exitMobileFullScreen());
      }
    }
  }
}
