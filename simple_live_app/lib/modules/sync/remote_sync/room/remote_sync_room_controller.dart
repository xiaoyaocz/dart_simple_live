import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/services/account_sync_guard.dart';
import 'package:simple_live_app/services/bilibili_account_service.dart';
import 'package:simple_live_app/services/bulk_data_import_service.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_sync_merge.dart';
import 'package:simple_live_app/services/douyin_account_service.dart';
import 'package:simple_live_app/services/douyu_account_service.dart';
import 'package:simple_live_app/services/kuaishou_account_service.dart';
import 'package:simple_live_app/services/huya_account_service.dart';
import 'package:simple_live_app/services/iptv_service.dart';
import 'package:simple_live_app/models/db/iptv_favorite.dart';
import 'package:simple_live_app/modules/iptv/channels/iptv_channels_controller.dart';
import 'package:simple_live_app/services/signalr_service.dart';
import 'package:simple_live_app/widgets/sync_progress_dialog.dart';
import 'package:simple_live_core/simple_live_core.dart';

class RemoteSyncRoomController extends BaseController {
  final String roomId;
  final SignalRService signalR = SignalRService();
  RemoteSyncRoomController(this.roomId) {
    if (roomId.isNotEmpty) {
      currentRoomId.value = roomId;
    }
  }
  StreamSubscription? _roomDestroyedSubscription;
  StreamSubscription? _roomUserUpdatedSubscription;
  StreamSubscription? _onFavoriteSubscription;
  StreamSubscription? _onHistorySubscription;
  StreamSubscription? _onShieldWordSubscription;
  StreamSubscription? _onBiliAccountSubscription;
  StreamSubscription? _onDouyuAccountSubscription;
  StreamSubscription? _onDouyinAccountSubscription;
  StreamSubscription? _onKuaishouAccountSubscription;
  StreamSubscription? _onHuyaAccountSubscription;
  StreamSubscription? _onIptvFavoriteSubscription;
  var currentRoomId = "--".obs;
  RxList<RoomUser> roomUsers = <RoomUser>[].obs;
  bool get hasValidRoomId =>
      currentRoomId.value.trim().length == SignalRService.kRoomIdLength;

  Timer? _timer;

  final Map<String, Future<void>> _chunkQueues = {};
  final Map<String, _IncomingChunkBatch> _chunkBatches = {};

  Future<Resp> _sendJsonChunks<T>({
    required List<T> items,
    required bool overlay,
    required String label,
    required String action,
    required Object? Function(T item) toJson,
  }) async {
    final policy = BulkDataImportService.policyForCount(items.length);
    final chunkSize = policy.scale == BulkDataScale.normal
        ? items.length
        : policy.dbBatchSize;
    final chunkTotal =
        items.isEmpty ? 1 : ((items.length - 1) ~/ chunkSize) + 1;
    final batchId =
        "${action}_${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(0xFFFFFF).toRadixString(16)}";
    Log.i(
        "房间发送$label：count=${items.length} scale=${policy.label} batch=$batchId");
    if (items.isEmpty) {
      SyncProgressDialog.update(SyncProgress(
        stage: "发送$label",
        current: 0,
        total: 0,
        message: "发送空列表",
      ));
      return signalR.sendContent(
        roomName: currentRoomId.value,
        action: action,
        overlay: overlay,
        content: json.encode(const []),
        extraPayload: {
          "chunkIndex": 1,
          "chunkTotal": 1,
          "itemStart": 0,
          "itemEnd": 0,
          "itemTotal": 0,
          "batchId": batchId,
        },
      );
    }
    Resp? lastResp;
    for (var start = 0; start < items.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, items.length).toInt();
      final chunkIndex = (start ~/ chunkSize) + 1;
      final chunk = items.sublist(start, end);
      final content = json.encode(chunk.map(toJson).toList());
      SyncProgressDialog.update(SyncProgress(
        stage: "发送$label",
        current: end,
        total: items.length,
        message: "发送第 $chunkIndex/$chunkTotal 段，$end/${items.length}",
      ));
      lastResp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: action,
        overlay: overlay && start == 0,
        content: content,
        extraPayload: {
          "chunkIndex": chunkIndex,
          "chunkTotal": chunkTotal,
          "itemStart": start,
          "itemEnd": end,
          "itemTotal": items.length,
          "batchId": batchId,
        },
      );
      Log.i(
        "房间发送$label分段：${start + 1}-$end/${items.length} bytes=${content.length}",
      );
      if (!lastResp.isSuccess) {
        return lastResp;
      }
      await Future<void>.delayed(Duration.zero);
    }
    return lastResp ?? Resp(false, "没有可同步的数据", null);
  }

  var countDown = 600.obs;

  @override
  void onInit() {
    connect();
    super.onInit();
  }

  void connect() async {
    try {
      listenSignalR();
      await signalR.connect();
      if (signalR.state == SignalRConnectionState.connected) {
        if (roomId.isEmpty) {
          createRoom();
        } else {
          joinRoom(roomId);
        }
      }
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("连接同步服务失败：${_formatSyncError(e)}");
      Get.back();
    }
  }

  void createRoom() async {
    try {
      var resp = await signalR.createRoom();
      if (resp.isSuccess && (resp.data?.trim().isNotEmpty ?? false)) {
        currentRoomId.value = resp.data!.trim();
        _startTimer();
      } else {
        SmartDialog.showToast(
          resp.message.isEmpty
              ? "创建房间失败：服务未返回房间号"
              : "创建房间失败：${_formatSyncError(resp.message)}",
        );
        Get.back();
      }
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("创建房间失败：${_formatSyncError(e)}");
      Get.back();
    }
  }

  void _startTimer() {
    // 倒计时5分钟，自动关闭页面
    countDown.value = 600;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      countDown--;
      if (countDown <= 0) {
        timer.cancel();
        Get.back();
      }
    });
  }

  void joinRoom(String roomId) async {
    try {
      var resp = await signalR.joinRoom(roomId);
      if (!resp.isSuccess) {
        SmartDialog.showToast(resp.message);
        Get.back();
      }
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("加入房间失败：${_formatSyncError(e)}");
      Get.back();
    }
  }

  String _formatSyncError(Object e) {
    final text =
        e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    if (text.isEmpty) {
      return "未知错误";
    }
    return text;
  }

  void listenSignalR() {
    _roomDestroyedSubscription = signalR.onRoomDestroyedStream.listen((roomId) {
      SmartDialog.showToast("房间已被销毁");
      Get.back();
    });
    _roomUserUpdatedSubscription = signalR.onRoomUserUpdatedStream.listen(
      (roomUsers) {
        this.roomUsers.assignAll(roomUsers);
      },
    );
    _onFavoriteSubscription = signalR.onFavoriteStream.listen((data) {
      _enqueueChunk(
        kind: "favorite",
        label: "关注列表",
        stageLabel: "关注",
        payload: data,
        importChunk: BulkDataImportService.importFollowUsers,
        refreshEvent: Constant.kUpdateFollow,
      );
    });
    _onHistorySubscription = signalR.onHistoryStream.listen((data) {
      _enqueueChunk(
        kind: "history",
        label: "历史记录",
        stageLabel: "历史",
        payload: data,
        importChunk: BulkDataImportService.importHistories,
        refreshEvent: Constant.kUpdateHistory,
      );
    });
    _onShieldWordSubscription = signalR.onShieldWordStream.listen((data) {
      _enqueueChunk(
        kind: "shield",
        label: "屏蔽词",
        stageLabel: "屏蔽词",
        payload: data,
        importChunk: BulkDataImportService.importShieldValues,
      );
    });
    _onBiliAccountSubscription = signalR.onBiliAccountStream.listen((data) {
      onReceiveBiliAccount(data);
    });
    _onDouyuAccountSubscription = signalR.onDouyuAccountStream.listen((data) {
      onReceiveDouyuAccount(data);
    });
    _onDouyinAccountSubscription = signalR.onDouyinAccountStream.listen((data) {
      onReceiveDouyinAccount(data);
    });
    _onKuaishouAccountSubscription =
        signalR.onKuaishouAccountStream.listen((data) {
      onReceiveKuaishouAccount(data);
    });
    _onHuyaAccountSubscription = signalR.onHuyaAccountStream.listen((data) {
      onReceiveHuyaAccount(data);
    });
    _onIptvFavoriteSubscription = signalR.onIptvFavoriteStream.listen((data) {
      onReceiveIptvFavorite(data);
    });
  }

  SyncProgress _stageProgress(String stage, RoomSyncPayload payload) {
    final total =
        payload.itemTotal > 0 ? payload.itemTotal : payload.chunkTotal;
    final current =
        payload.itemTotal > 0 ? payload.itemEnd : payload.chunkIndex;
    return SyncProgress(
      stage: stage,
      current: current,
      total: total,
      message: payload.chunkTotal > 1
          ? "接收第 ${payload.chunkIndex}/${payload.chunkTotal} 段"
          : stage,
    );
  }

  SyncProgressCallback _wrapPayloadProgress(RoomSyncPayload payload) {
    return (progress) {
      if (payload.itemTotal <= 0) {
        SyncProgressDialog.update(progress);
        return;
      }
      final current = (payload.itemStart + progress.current)
          .clamp(0, payload.itemTotal)
          .toInt();
      SyncProgressDialog.update(SyncProgress(
        stage: progress.stage,
        current: current,
        total: payload.itemTotal,
        message: "${progress.stage} $current/${payload.itemTotal}",
      ));
    };
  }

  void _enqueueChunk({
    required String kind,
    required String label,
    required String stageLabel,
    required RoomSyncPayload payload,
    required _ChunkImporter importChunk,
    String? refreshEvent,
  }) {
    final senderKey = payload.senderId ?? "unknown";
    final queueKey = "$kind:$senderKey";
    final previous = _chunkQueues[queueKey] ?? Future<void>.value();
    _chunkQueues[queueKey] = previous.catchError((_) {}).then((_) {
      return _handleChunk(
        kind: kind,
        label: label,
        stageLabel: stageLabel,
        payload: payload,
        importChunk: importChunk,
        refreshEvent: refreshEvent,
      );
    });
  }

  Future<void> _handleChunk({
    required String kind,
    required String label,
    required String stageLabel,
    required RoomSyncPayload payload,
    required _ChunkImporter importChunk,
    String? refreshEvent,
  }) async {
    final senderKey = payload.senderId ?? "unknown";
    final batchMapKey = "$kind:$senderKey";
    final batchKey = "$senderKey:${payload.batchId ?? "legacy"}";
    final current = _chunkBatches[batchMapKey];
    final startsNewBatch =
        current == null || current.key != batchKey || payload.chunkIndex <= 1;

    if (!startsNewBatch && current.aborted) {
      return;
    }

    final batch = startsNewBatch
        ? _IncomingChunkBatch(
            key: batchKey,
            chunkTotal: payload.chunkTotal,
            itemTotal: payload.itemTotal,
          )
        : current;
    _chunkBatches[batchMapKey] = batch;

    if (payload.chunkTotal != batch.chunkTotal) {
      _abortChunkBatch(batchMapKey, batch, label, "$label分片总数不一致");
      return;
    }
    if (payload.chunkIndex != batch.nextIndex) {
      _abortChunkBatch(
        batchMapKey,
        batch,
        label,
        "$label分片顺序不完整，期望第 ${batch.nextIndex} 段，实际第 ${payload.chunkIndex} 段",
      );
      return;
    }

    final stopwatch = Stopwatch()..start();
    try {
      SyncProgressDialog.show(_stageProgress("接收$stageLabel", payload));
      final jsonBody = json.decode(payload.content);
      if (jsonBody is! List) {
        throw FormatException("$label格式不是数组");
      }

      final result = await importChunk(
        jsonBody,
        overwrite: payload.overlay,
        onProgress: _wrapPayloadProgress(payload),
      );
      stopwatch.stop();
      batch.imported += result.imported;
      batch.skipped += result.skipped;
      batch.nextIndex++;

      Log.i(
        "房间同步$label分片完成：${result.logSummary} "
        "chunk=${payload.chunkIndex}/${payload.chunkTotal} "
        "bytes=${payload.content.length} elapsed=${stopwatch.elapsedMilliseconds}ms",
      );

      if (!payload.isLastChunk) {
        return;
      }

      if (refreshEvent != null) {
        EventBus.instance.emit(refreshEvent, 0);
      }
      Log.i(
        "房间同步$label批次完成：imported=${batch.imported} "
        "skipped=${batch.skipped}",
      );
      final total = payload.itemTotal > 0 ? payload.itemTotal : batch.imported;
      SmartDialog.showToast("已同步$label（$total 条）");
      SyncProgressDialog.dismiss();
      _chunkBatches.remove(batchMapKey);
    } catch (e) {
      stopwatch.stop();
      _abortChunkBatch(batchMapKey, batch, label, "$e");
      Log.logPrint(e);
    }
  }

  void _abortChunkBatch(
    String batchMapKey,
    _IncomingChunkBatch batch,
    String label,
    String message,
  ) {
    batch.aborted = true;
    _chunkBatches[batchMapKey] = batch;
    SyncProgressDialog.dismiss();
    SmartDialog.showToast("同步失败：$message，请重新完整发送$label");
  }

  void onReceiveBiliAccount(RoomSyncPayload payload) async {
    if (!await AccountSyncGuard.confirmReceive("哔哩哔哩", source: "远程同步房间")) {
      return;
    }
    try {
      var jsonBody = json.decode(payload.content);
      if (jsonBody is! Map) {
        throw const FormatException("账号数据格式不是对象");
      }
      var cookie = jsonBody['cookie']?.toString() ?? "";
      if (cookie.isEmpty) {
        throw const FormatException("账号 Cookie 为空");
      }
      BiliBiliAccountService.instance.setCookie(cookie);
      BiliBiliAccountService.instance.loadUserInfo();
      SmartDialog.showToast('已同步哔哩哔哩账号');
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    }
  }

  void onReceiveDouyuAccount(RoomSyncPayload payload) async {
    if (!await AccountSyncGuard.confirmReceive("斗鱼", source: "远程同步房间")) {
      return;
    }
    try {
      var jsonBody = json.decode(payload.content);
      if (jsonBody is! Map) {
        throw const FormatException("账号数据格式不是对象");
      }
      var cookie = jsonBody['cookie']?.toString() ?? "";
      DouyuAccountService.instance.setCookie(
        cookie,
        ltp0: jsonBody['ltp0']?.toString(),
        dyDid: jsonBody['dyDid']?.toString(),
      );
      SmartDialog.showToast(cookie.isEmpty ? '已清除斗鱼账号' : '已同步斗鱼账号');
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    }
  }

  void onReceiveDouyinAccount(RoomSyncPayload payload) async {
    if (!await AccountSyncGuard.confirmReceive("抖音", source: "远程同步房间")) {
      return;
    }
    try {
      var jsonBody = json.decode(payload.content);
      if (jsonBody is! Map) {
        throw const FormatException("账号数据格式不是对象");
      }
      var cookie = jsonBody['cookie']?.toString() ?? "";
      if (cookie.isEmpty) {
        DouyinAccountService.instance.clearCookie();
        SmartDialog.showToast('已清除抖音账号');
      } else {
        DouyinAccountService.instance.setCookie(cookie);
        SmartDialog.showToast('已同步抖音账号');
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    }
  }

  void onReceiveKuaishouAccount(RoomSyncPayload payload) async {
    if (!await AccountSyncGuard.confirmReceive("快手", source: "远程同步房间")) {
      return;
    }
    try {
      var jsonBody = json.decode(payload.content);
      if (jsonBody is! Map) {
        throw const FormatException("账号数据格式不是对象");
      }
      var cookie = jsonBody['cookie']?.toString() ?? "";
      if (cookie.isEmpty) {
        throw const FormatException("账号 Cookie 为空");
      }
      var kww = jsonBody['kww']?.toString() ?? "";
      final expiresAtMs = (jsonBody['cookieExpiresAt'] as num?)?.toInt() ?? 0;
      KuaishouAccountService.instance.setCookie(
        cookie,
        kww: kww.isEmpty ? null : kww,
        expiresAt: expiresAtMs > 0
            ? DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
            : null,
      );
      SmartDialog.showToast('已同步快手账号');
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    }
  }

  void onReceiveHuyaAccount(RoomSyncPayload payload) async {
    if (!await AccountSyncGuard.confirmReceive("虎牙", source: "远程同步房间")) {
      return;
    }
    try {
      var jsonBody = json.decode(payload.content);
      if (jsonBody is! Map) {
        throw const FormatException("账号数据格式不是对象");
      }
      var cookie = jsonBody['cookie']?.toString() ?? "";
      if (cookie.isEmpty) {
        throw const FormatException("账号 Cookie 为空");
      }
      final expiresAtMs = (jsonBody['cookieExpiresAt'] as num?)?.toInt() ?? 0;
      HuyaAccountService.instance.setCookie(
        cookie,
        expiresAt: expiresAtMs > 0
            ? DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
            : null,
      );
      SmartDialog.showToast('已同步虎牙账号');
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    }
  }

  /// 接收IPTV频道收藏并写入本地
  void onReceiveIptvFavorite(RoomSyncPayload payload) async {
    try {
      SyncProgressDialog.show(_stageProgress("接收IPTV收藏", payload));
      final jsonBody = json.decode(payload.content);
      if (jsonBody is! List) throw const FormatException("IPTV收藏格式错误");
      final service = IptvService.instance;
      // 覆盖模式先清空现有收藏
      if (payload.overlay) {
        for (final fav in service.getFavorites()) {
          await service.favoriteBox.delete(fav.id);
        }
      }
      for (final item in jsonBody) {
        final fav =
            IptvFavorite.fromJson(Map<String, dynamic>.from(item as Map));
        await service.favoriteBox.put(fav.id, fav);
      }
      SmartDialog.showToast("已同步IPTV收藏");
      if (Get.isRegistered<IptvChannelsController>()) {
        Get.find<IptvChannelsController>().refreshFavorites();
      }
    } catch (e) {
      SmartDialog.showToast("IPTV收藏同步失败:$e");
      Log.logPrint(e);
    }
  }

  Future<bool> showOverlayDialog() async {
    var overlay = await Utils.showAlertDialog(
      "是否覆盖远端数据？",
      title: "数据覆盖",
      confirm: "覆盖",
      cancel: "不覆盖",
    );
    return overlay;
  }

  void syncFollow() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }

      var overlay = await showOverlayDialog();
      SyncProgressDialog.show(const SyncProgress(stage: "准备发送关注"));
      var users = DBService.instance.getFollowList();
      final tagNamesByUserId = FollowSyncMerge.buildTagNameIndex(
        DBService.instance.getFollowTagList(),
      );
      var resp = await _sendJsonChunks(
        items: users,
        label: "关注",
        action: "SendFavorite",
        overlay: overlay,
        toJson: (item) => FollowSyncMerge.followToSyncJson(
          item,
          tagNamesByUserId,
        ),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送关注列表");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("发送失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncHistory() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      var overlay = await showOverlayDialog();
      SyncProgressDialog.show(const SyncProgress(stage: "准备发送历史"));
      var histores = DBService.instance.getHistores();
      var resp = await _sendJsonChunks(
        items: histores,
        label: "历史",
        action: "SendHistory",
        overlay: overlay,
        toJson: (item) => item.toJson(),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送历史记录");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("发送失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncBlockedWord() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      var overlay = await showOverlayDialog();
      SyncProgressDialog.show(const SyncProgress(stage: "准备发送屏蔽词"));
      var shieldList = AppSettingsController.instance.allShieldValues.toList();
      var resp = await _sendJsonChunks(
        items: shieldList,
        label: "屏蔽词",
        action: "SendShieldWord",
        overlay: overlay,
        toJson: (item) => item,
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送屏蔽词");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("发送失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncBiliAccount() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      if (!BiliBiliAccountService.instance.logined.value) {
        SmartDialog.showToast("未登录哔哩哔哩");
        return;
      }
      if (!await AccountSyncGuard.confirmSend("哔哩哔哩", channel: "远程同步房间")) {
        return;
      }
      SyncProgressDialog.show(const SyncProgress(stage: "发送哔哩哔哩账号"));

      var resp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: "SendBiliAccount",
        overlay: true,
        content: json.encode({
          "cookie": BiliBiliAccountService.instance.cookie,
        }),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送哔哩哔哩账号");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncDouyuAccount() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      if (!DouyuAccountService.instance.hasCookie.value) {
        SmartDialog.showToast("未配置斗鱼 Cookie");
        return;
      }
      if (!await AccountSyncGuard.confirmSend("斗鱼", channel: "远程同步房间")) {
        return;
      }
      SyncProgressDialog.show(const SyncProgress(stage: "发送斗鱼账号"));

      var resp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: "SendDouyuAccount",
        overlay: true,
        content: json.encode({
          "cookie": DouyuAccountService.instance.cookie,
          // 续期凭据可选：旧版本接收端只读 cookie 字段，自动忽略
          if (DouyuAccountService.instance.ltp0.isNotEmpty)
            "ltp0": DouyuAccountService.instance.ltp0,
          if (DouyuAccountService.instance.dyDid.isNotEmpty)
            "dyDid": DouyuAccountService.instance.dyDid,
        }),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送斗鱼账号");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncDouyinAccount() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      if (!DouyinAccountService.instance.hasCookie.value) {
        SmartDialog.showToast("未配置抖音 Cookie");
        return;
      }
      if (!await AccountSyncGuard.confirmSend("抖音", channel: "远程同步房间")) {
        return;
      }
      SyncProgressDialog.show(const SyncProgress(stage: "发送抖音账号"));

      var resp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: "SendDouyinAccount",
        overlay: true,
        content: json.encode({
          "cookie": DouyinAccountService.instance.cookie,
        }),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送抖音账号");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncKuaishouAccount() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      final account = KuaishouAccountService.instance;
      if (!account.hasCookie.value) {
        SmartDialog.showToast("未配置快手 Cookie");
        return;
      }
      if (!await AccountSyncGuard.confirmSend("快手", channel: "远程同步房间")) {
        return;
      }
      SyncProgressDialog.show(const SyncProgress(stage: "发送快手账号"));

      var resp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: "SendKuaishouAccount",
        overlay: true,
        content: json.encode({
          "cookie": account.cookie,
          "kww": account.kww,
          "cookieExpiresAt": account.cookieExpiresAtMs.value,
        }),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送快手账号");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void syncHuyaAccount() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      final account = HuyaAccountService.instance;
      if (!account.hasCookie.value) {
        SmartDialog.showToast("未配置虎牙 Cookie");
        return;
      }
      if (!await AccountSyncGuard.confirmSend("虎牙", channel: "远程同步房间")) {
        return;
      }
      SyncProgressDialog.show(const SyncProgress(stage: "发送虎牙账号"));

      var resp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: "SendHuyaAccount",
        overlay: true,
        content: json.encode({
          "cookie": account.cookie,
          "cookieExpiresAt": account.cookieExpiresAtMs.value,
        }),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送虎牙账号");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  /// 发送IPTV频道收藏列表
  void syncIptvFavorite() async {
    try {
      if (roomUsers.length <= 1) {
        SmartDialog.showToast("无设备连接");
        return;
      }
      final overlay = await showOverlayDialog();
      SyncProgressDialog.show(const SyncProgress(stage: "发送IPTV收藏"));
      final favorites = IptvService.instance.getFavorites();
      final data = favorites.map((e) => e.toJson()).toList();
      final resp = await signalR.sendContent(
        roomName: currentRoomId.value,
        action: "SendIptvFavorite",
        overlay: overlay,
        content: json.encode(data),
      );
      if (resp.isSuccess) {
        SmartDialog.showToast("已发送IPTV收藏列表");
      } else {
        SmartDialog.showToast("发送失败:${resp.message}");
      }
    } catch (e) {
      SmartDialog.showToast("同步失败:$e");
      Log.logPrint(e);
    } finally {
      SyncProgressDialog.dismiss();
    }
  }

  void showQRInfo() {
    if (!hasValidRoomId) {
      SmartDialog.showToast("房间号还未创建完成");
      return;
    }
    Utils.showBottomSheet(
      title: "房间信息",
      scrollable: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          QrImageView(
            data: currentRoomId.value,
            version: QrVersions.auto,
            backgroundColor: Colors.white,
            padding: AppStyle.edgeInsetsA12,
            size: 200,
          ),
          AppStyle.vGap24,
          Text(
            currentRoomId.value,
            textAlign: TextAlign.center,
            style: Get.textTheme.titleLarge,
          ),
          Text(
            "当前服务：${SignalRService.configuredServerLabel}\n"
            "请让另一台设备选择相同服务后扫码\n"
            "自建服务器与 Cloudflare 的房间不互通",
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  @override
  void onClose() {
    _timer?.cancel();
    _roomDestroyedSubscription?.cancel();
    _roomUserUpdatedSubscription?.cancel();
    _onFavoriteSubscription?.cancel();
    _onHistorySubscription?.cancel();
    _onShieldWordSubscription?.cancel();
    _onBiliAccountSubscription?.cancel();
    _onDouyuAccountSubscription?.cancel();
    _onDouyinAccountSubscription?.cancel();
    _onKuaishouAccountSubscription?.cancel();
    _onHuyaAccountSubscription?.cancel();
    _onIptvFavoriteSubscription?.cancel();
    signalR.dispose();
    super.onClose();
  }
}

typedef _ChunkImporter = Future<BulkImportResult> Function(
  dynamic rawItems, {
  bool overwrite,
  SyncProgressCallback? onProgress,
});

class _IncomingChunkBatch {
  final String key;
  final int chunkTotal;
  final int itemTotal;
  int nextIndex = 1;
  int imported = 0;
  int skipped = 0;
  bool aborted = false;

  _IncomingChunkBatch({
    required this.key,
    required this.chunkTotal,
    required this.itemTotal,
  });
}
