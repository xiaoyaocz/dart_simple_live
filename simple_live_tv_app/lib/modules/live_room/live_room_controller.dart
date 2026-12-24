import 'dart:async';
import 'dart:io';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';

class LiveRoomController extends PlayerController with WidgetsBindingObserver {
  final Site pSite;
  final String pRoomId;
  late LiveDanmaku liveDanmaku;
  LiveRoomController({
    required this.pSite,
    required this.pRoomId,
  }) {
    rxSite = pSite.obs;
    rxRoomId = pRoomId.obs;
    liveDanmaku = site.liveSite.getDanmaku();
  }
  final FocusNode focusNode = FocusNode();
  late Rx<Site> rxSite;
  Site get site => rxSite.value;
  late Rx<String> rxRoomId;
  String get roomId => rxRoomId.value;

  Rx<LiveRoomDetail?> detail = Rx<LiveRoomDetail?>(null);
  var online = 0.obs;
  var followed = false.obs;
  var liveStatus = false.obs;

  /// 清晰度数据
  RxList<LivePlayQuality> qualites = RxList<LivePlayQuality>();

  /// 当前清晰度
  var currentQuality = -1;
  var currentQualityInfo = "".obs;

  /// 线路数据
  RxList<String> playUrls = RxList<String>();

  Map<String, String>? playHeaders;

  /// 当前线路
  var currentLineIndex = -1;
  var currentLineInfo = "".obs;

  /// 是否处于后台
  var isBackground = false;

  var datetime = "00:00".obs;

  void initTimer() {
    Timer.periodic(const Duration(seconds: 1), (timer) {
      var now = DateTime.now();
      datetime.value =
          "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
    });
  }

  /// 双击退出Flag
  bool doubleClickExit = false;

  /// 双击退出Timer
  Timer? doubleClickTimer;

  @override
  void onInit() {
    initTimer();
    showDanmakuState.value = AppSettingsController.instance.danmuEnable.value;
    followed.value = DBService.instance.getFollowExist("${site.id}_$roomId");

    loadData();

    super.onInit();
  }

  void refreshRoom() {
    //messages.clear();

    liveDanmaku.stop();

    loadData();
  }

  /// 初始化弹幕接收事件
  void initDanmau() {
    liveDanmaku.onMessage = onWSMessage;
  }

  /// 接收到WebSocket信息
  void onWSMessage(LiveMessage msg) {
    if (msg.type == LiveMessageType.chat) {
      // 关键词屏蔽检查
      for (var keyword in AppSettingsController.instance.shieldList) {
        Pattern? pattern;
        if (Utils.isRegexFormat(keyword)) {
          String removedSlash = Utils.removeRegexFormat(keyword);
          try {
            pattern = RegExp(removedSlash);
          } catch (e) {
            // should avoid this during add keyword
            Log.d("关键词：$keyword 正则格式错误");
          }
        } else {
          pattern = keyword;
        }
        if (pattern != null && msg.message.contains(pattern)) {
          Log.d("关键词：$keyword\n已屏蔽消息内容：${msg.message}");
          return;
        }
      }

      if (!liveStatus.value || isBackground) {
        return;
      }

      addDanmaku([
        DanmakuContentItem(
          msg.message,
          color: Color.fromARGB(255, msg.color.r, msg.color.g, msg.color.b),
        ),
      ]);
    } else if (msg.type == LiveMessageType.online) {
      online.value = msg.data;
    } else if (msg.type == LiveMessageType.superChat) {
      //superChats.add(msg.data);
    }
  }

  /// 加载直播间信息
  void loadData() async {
    try {
      SmartDialog.showLoading(msg: "");
      pageLoadding.value = true;
      detail.value = await site.liveSite.getRoomDetail(roomId: roomId);

      addHistory();
      online.value = detail.value!.online;
      liveStatus.value = detail.value!.status || detail.value!.isRecord;
      if (liveStatus.value) {
        getPlayQualites();
      }
      if (detail.value!.isRecord) {
        SmartDialog.showToast("当前主播未开播，正在轮播录像");
      }

      initDanmau();
      liveDanmaku.start(detail.value?.danmakuData);
    } catch (e) {
      SmartDialog.showToast(e.toString());
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
      pageLoadding.value = false;
    }
  }

  /// 初始化播放器
  void getPlayQualites() async {
    qualites.clear();
    currentQuality = -1;
    try {
      var playQualites =
          await site.liveSite.getPlayQualites(detail: detail.value!);

      if (playQualites.isEmpty) {
        SmartDialog.showToast("无法读取播放清晰度");
        return;
      }
      qualites.value = playQualites;
      var qualityLevel = AppSettingsController.instance.qualityLevel.value;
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

      getPlayUrl();
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("无法读取播放清晰度");
    }
  }

  void getPlayUrl() async {
    playUrls.clear();
    currentQualityInfo.value = qualites[currentQuality].quality;
    currentLineInfo.value = "";
    currentLineIndex = -1;
    var playUrl = await site.liveSite
        .getPlayUrls(detail: detail.value!, quality: qualites[currentQuality]);
    if (playUrl.urls.isEmpty) {
      SmartDialog.showToast("无法读取播放地址");
      return;
    }
    playUrls.value = playUrl.urls;
    playHeaders = playUrl.headers;
    currentLineIndex = 0;
    if (AppSettingsController.instance.useExoPlayer.value) {
      final hlsIndex =
          playUrls.indexWhere((u) => u.toLowerCase().contains('.m3u8'));
      if (hlsIndex != -1) {
        currentLineIndex = hlsIndex;
      }
    }
    currentLineInfo.value = "线路${currentLineIndex + 1}";
    //重置错误次数
    mediaErrorRetryCount = 0;
    setPlayer();
  }

  void changePlayLine(int index) {
    currentLineIndex = index;
    //重置错误次数
    mediaErrorRetryCount = 0;
    setPlayer();
  }

  Timer? _stallWatchdogTimer;
  int _setPlayerSeq = 0;
  Duration _lastCheckedPos = Duration.zero;
  int _stalledSeconds = 0;
  int _lastExoRenderedFrames = 0;
  int _lastExoDroppedFrames = 0;

  void _cancelWatchdogs() {
    _stallWatchdogTimer?.cancel();
    _stallWatchdogTimer = null;
    _stalledSeconds = 0;
  }

  void setPlayer() async {
    final seq = ++_setPlayerSeq;
    _cancelWatchdogs();
    currentLineInfo.value = "线路${currentLineIndex + 1}";
    errorMsg.value = "";
    final url = playUrls[currentLineIndex];
    final wantExo = Platform.isAndroid &&
        AppSettingsController.instance.useExoPlayer.value &&
        url.toLowerCase().contains('.m3u8');

    _lastCheckedPos = Duration.zero;
    _stalledSeconds = 0;
    _lastExoRenderedFrames = 0;
    _lastExoDroppedFrames = 0;

    if (wantExo) {
      try {
        await player.stop();
      } catch (_) {}
      try {
        await openExoPlayer(url, playHeaders)
            .timeout(PlayerPlaybackConfig.openTimeout);
      } catch (e) {
        if (seq != _setPlayerSeq || isClosed) return;
        Log.d("ExoPlayer打开失败：$e");
        _tryDowngradeQuality("当前画质无法播放");
        return;
      }
      if (seq != _setPlayerSeq || isClosed) return;
    } else {
      if (AppSettingsController.instance.useExoPlayer.value &&
          !url.toLowerCase().contains('.m3u8')) {
        Log.d("当前线路为FLV，自动使用media_kit");
      }
      await disposeExoPlayer();
      if (seq != _setPlayerSeq || isClosed) return;
      // 初始化播放器并设置 ao 参数
      await initializePlayer();
      if (seq != _setPlayerSeq || isClosed) return;
      await player.open(
        Media(
          url,
          httpHeaders: playHeaders,
        ),
      );
      if (seq != _setPlayerSeq || isClosed) return;
    }

    // 仅检测网络正常但解码跟不上/不出画面的情况；网络缓冲中不计入异常
    _stallWatchdogTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (seq != _setPlayerSeq || isClosed || !liveStatus.value) {
        timer.cancel();
        return;
      }
      if (usingExoPlayer.value) {
        final curRendered = exoRenderedFrames.value;
        final curDropped = exoDroppedFrames.value;
        final framesDelta = curRendered - _lastExoRenderedFrames;
        final droppedDelta = curDropped - _lastExoDroppedFrames;
        _lastExoRenderedFrames = curRendered;
        _lastExoDroppedFrames = curDropped;

        if (exoIsBuffering.value || !exoIsPlaying.value) {
          _stalledSeconds = 0;
          return;
        }

        final sourceFps = exoSourceFps.value;
        final minHealthyFps = sourceFps > 0 ? sourceFps * 0.4 : 5.0;
        final decoderHealthy = exoFirstFrameRendered.value &&
            framesDelta >= minHealthyFps &&
            droppedDelta <= framesDelta;
        if (decoderHealthy) {
          _stalledSeconds = 0;
        } else {
          _stalledSeconds += 1;
          if (_stalledSeconds >= PlayerPlaybackConfig.stallThresholdSeconds) {
            Log.w(
                "ExoPlayer解码性能不足(firstFrame=${exoFirstFrameRendered.value}, fps=${sourceFps.toStringAsFixed(1)}, framesDelta=$framesDelta, droppedDelta=$droppedDelta)，触发自动降级");
            timer.cancel();
            _tryDowngradeQuality("当前画质解码跟不上");
          }
        }
        return;
      }
      if (player.state.buffering) {
        _stalledSeconds = 0;
        return;
      }
      final pos = player.state.position;
      if (pos > _lastCheckedPos) {
        _lastCheckedPos = pos;
        _stalledSeconds = 0;
      } else {
        _stalledSeconds += 1;
        if (_stalledSeconds >= PlayerPlaybackConfig.stallThresholdSeconds) {
          timer.cancel();
          _tryDowngradeQuality("当前画质解码异常或无画面");
        }
      }
    });

    Log.d("播放链接(${wantExo ? 'ExoPlayer' : 'media_kit'})\r\n：$url");
  }

  void _tryDowngradeQuality(String reason) {
    if (currentQuality >= 0 && currentQuality + 1 < qualites.length) {
      currentQuality += 1;
      final nextName = qualites[currentQuality].quality;
      Log.w("$reason，自动降级清晰度至: $nextName");
      SmartDialog.showToast("$reason，已自动切换至「$nextName」");
      getPlayUrl();
    } else if (currentLineIndex + 1 < playUrls.length) {
      Log.w("$reason，已无更低清晰度，切换下一线路");
      SmartDialog.showToast("$reason，正在切换线路");
      changePlayLine(currentLineIndex + 1);
    }
  }

  @override
  void mediaEnd() async {
    if (mediaErrorRetryCount < 2) {
      Log.d("播放结束，尝试第${mediaErrorRetryCount + 1}次刷新");
      if (mediaErrorRetryCount == 1) {
        //延迟一秒再刷新
        await Future.delayed(const Duration(seconds: 1));
      }
      mediaErrorRetryCount += 1;
      //刷新一次
      setPlayer();
      return;
    }

    Log.d("播放结束");
    // 遍历线路，如果全部链接都断开就是直播结束了
    if (playUrls.length - 1 == currentLineIndex) {
      liveStatus.value = false;
    } else {
      changePlayLine(currentLineIndex + 1);

      //setPlayer();
    }
  }

  int mediaErrorRetryCount = 0;
  @override
  void mediaError(String error) async {
    final lower = error.toLowerCase();
    final isCodecOrExoError = usingExoPlayer.value &&
        (lower.contains('decoder') ||
            lower.contains('mediacodec') ||
            lower.contains('exceeds') ||
            lower.contains('format') ||
            lower.contains('video'));
    if (isCodecOrExoError &&
        currentQuality >= 0 &&
        currentQuality + 1 < qualites.length) {
      _tryDowngradeQuality("当前画质解码失败");
      return;
    }
    if (mediaErrorRetryCount < 2) {
      Log.d("播放失败，尝试第${mediaErrorRetryCount + 1}次刷新");
      if (mediaErrorRetryCount == 1) {
        //延迟一秒再刷新
        await Future.delayed(PlayerPlaybackConfig.retryDelay);
      }
      mediaErrorRetryCount += 1;
      //刷新一次
      setPlayer();
      return;
    }

    if (playUrls.length - 1 == currentLineIndex) {
      errorMsg.value = "播放失败";
      SmartDialog.showToast("播放失败:$error");
    } else {
      //currentLineIndex += 1;
      //setPlayer();
      changePlayLine(currentLineIndex + 1);
    }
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

  /// 关注用户
  void followUser() {
    if (detail.value == null) {
      return;
    }
    var id = "${site.id}_$roomId";
    DBService.instance.addFollow(
      FollowUser(
        id: id,
        roomId: roomId,
        siteId: site.id,
        userName: detail.value?.userName ?? "",
        face: detail.value?.userAvatar ?? "",
        addTime: DateTime.now(),
      ),
    );
    followed.value = true;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
    SmartDialog.showToast("已关注");
  }

  /// 取消关注用户
  void removeFollowUser() async {
    if (detail.value == null) {
      return;
    }
    // if (!await Utils.showAlertDialog("确定要取消关注该用户吗？", title: "取消关注")) {
    //   return;
    // }

    var id = "${site.id}_$roomId";
    DBService.instance.deleteFollow(id);
    followed.value = false;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
    SmartDialog.showToast("已取消关注");
  }

  void resetRoom(Site site, String roomId) async {
    if (this.site == site && this.roomId == roomId) {
      return;
    }

    _cancelWatchdogs();
    rxSite.value = site;
    rxRoomId.value = roomId;

    // 清除全部消息
    liveDanmaku.stop();

    danmakuController?.clear();

    // 重新设置LiveDanmaku
    liveDanmaku = site.liveSite.getDanmaku();

    // 停止播放
    await disposeExoPlayer();
    await player.stop();

    // 刷新信息
    loadData();
  }

  void nextChannel() {
    //读取正在直播的频道
    var liveChannels = FollowUserService.instance.livingList;
    if (liveChannels.isEmpty) {
      SmartDialog.showToast("没有正在直播的频道");
      return;
    }
    var index = liveChannels
        .indexWhere((element) => element.id == "${site.id}_$roomId");
    // if (index == -1) {
    //   //当前频道不在列表中

    //   return;
    // }
    index += 1;
    if (index >= liveChannels.length) {
      index = 0;
    }
    var nextChannel = liveChannels[index];

    resetRoom(Sites.allSites[nextChannel.siteId]!, nextChannel.roomId);
  }

  void prevChannel() {
    //读取正在直播的频道
    var liveChannels = FollowUserService.instance.livingList;
    if (liveChannels.isEmpty) {
      SmartDialog.showToast("没有正在直播的频道");
      return;
    }
    var index = liveChannels
        .indexWhere((element) => element.id == "${site.id}_$roomId");
    // if (index == -1) {
    //   //当前频道不在列表中

    //   return;
    // }
    index -= 1;
    if (index < 0) {
      index = liveChannels.length - 1;
    }
    var nextChannel = liveChannels[index];

    resetRoom(Sites.allSites[nextChannel.siteId]!, nextChannel.roomId);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.paused) {
      Log.d("进入后台");
      //进入后台，关闭弹幕
      danmakuController?.clear();
      isBackground = true;
    } else
    //返回前台
    if (state == AppLifecycleState.resumed) {
      Log.d("返回前台");
      isBackground = false;
    }
  }

  @override
  void onClose() {
    liveDanmaku.stop();

    danmakuController = null;
    super.onClose();
  }
}
