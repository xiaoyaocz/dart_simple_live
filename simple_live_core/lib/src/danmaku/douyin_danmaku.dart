import 'dart:async';
import 'emoticon_parser.dart';
import 'dart:convert';
import 'dart:io';
import 'package:protobuf/protobuf.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/web_socket_util.dart';

import 'proto/douyin.pb.dart';

class DouyinDanmakuArgs {
  final String webRid;
  final String roomId;
  final String userId;
  final String cookie;
  DouyinDanmakuArgs({
    required this.webRid,
    required this.roomId,
    required this.userId,
    required this.cookie,
  });
  @override
  String toString() {
    return json.encode({
      "webRid": webRid,
      "roomId": roomId,
      "userId": userId,
      "cookie": cookie,
    });
  }
}

class DouyinDanmaku implements LiveDanmaku {
  DouyinDanmaku({
    Future<String> Function(String roomId, String userId)? signProvider,
    WebScoketUtils Function({
      required String url,
      String? backupUrl,
      Map<String, dynamic>? headers,
      required int heartBeatTime,
      Function(dynamic)? onMessage,
      Function()? onReady,
      Function()? onHeartBeat,
      Function()? onReconnect,
      Function(String msg)? onClose,
    })? socketBuilder,
  })  : _signProvider = signProvider ?? DouyinSign.getSignatureAsync,
        _socketBuilder = socketBuilder;

  final Future<String> Function(String roomId, String userId) _signProvider;
  final WebScoketUtils Function({
    required String url,
    String? backupUrl,
    Map<String, dynamic>? headers,
    required int heartBeatTime,
    Function(dynamic)? onMessage,
    Function()? onReady,
    Function()? onHeartBeat,
    Function()? onReconnect,
    Function(String msg)? onClose,
  })? _socketBuilder;

  @override
  int heartbeatTime = 10 * 1000;

  @override
  Function(LiveMessage msg)? onMessage;
  @override
  Function(List<LiveMessage> msgs)? onMessageBatch;
  @override
  Function(String msg)? onClose;
  @override
  Function()? onReady;
  String serverUrl = "wss://webcast3-ws-web-lq.douyin.com/webcast/im/push/v2/";
  late DouyinDanmakuArgs danmakuArgs;
  WebScoketUtils? webScoketUtils;
  bool _stopped = false;
  int _startGeneration = 0;

  @override
  Future start(dynamic args) async {
    _stopped = false;
    final generation = ++_startGeneration;
    danmakuArgs = args as DouyinDanmakuArgs;
    var ts = DateTime.now().millisecondsSinceEpoch;
    var uri = Uri.parse(serverUrl).replace(
      scheme: "wss",
      queryParameters: {
        "app_name": "douyin_web",
        "version_code": "180800",
        "webcast_sdk_version": "1.3.0",
        "update_version_code": "1.3.0",
        "compress": "gzip",
        "cursor": "h-1_t-${ts}_r-1_d-1_u-1",
        "host": "https://live.douyin.com",
        "aid": "6383",
        "live_id": "1",
        "did_rule": "3",
        "debug": "false",
        "maxCacheMessageNumber": "20",
        "endpoint": "live_pc",
        "support_wrds": "1",
        "im_path": "/webcast/im/fetch/",
        "user_unique_id": danmakuArgs.userId,
        "device_platform": "web",
        "cookie_enabled": "true",
        "screen_width": "1920",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Mozilla",
        "browser_version": DouyinSite.kDefaultUserAgent.replaceAll(
          "Mozilla/",
          "",
        ),
        "browser_online": "true",
        "tz_name": "Asia/Shanghai",
        "identity": "audience",
        "room_id": danmakuArgs.roomId,
        "heartbeatDuration": "0",
      },
    );

    var sign = await _signProvider(
      danmakuArgs.roomId,
      danmakuArgs.userId,
    );
    if (_stopped || generation != _startGeneration) return;

    var url = "$uri&signature=$sign";
    var backupUrl = url.replaceAll("webcast3-ws-web-lq", "webcast5-ws-web-lf");
    final headers = <String, dynamic>{
      "User-Agent": DouyinSite.kDefaultUserAgent,
      "Cookie": danmakuArgs.cookie,
      "Origin": "https://live.douyin.com",
    };
    final socketBuilder = _socketBuilder;
    webScoketUtils = socketBuilder != null
        ? socketBuilder(
            url: url,
            backupUrl: backupUrl,
            headers: headers,
            heartBeatTime: heartbeatTime,
            onMessage: decodeMessage,
            onReady: () {
              onReady?.call();
              joinRoom(args);
            },
            onHeartBeat: heartbeat,
            onReconnect: () {
              onClose?.call("与服务器断开连接，正在尝试重连");
            },
            onClose: (e) {
              onClose?.call("服务器连接失败$e");
            },
          )
        : WebScoketUtils(
            url: url,
            backupUrl: backupUrl,
            headers: headers,
            heartBeatTime: heartbeatTime,
            onMessage: (e) {
              decodeMessage(e);
            },
            onReady: () {
              onReady?.call();
              joinRoom(args);
            },
            onHeartBeat: () {
              heartbeat();
            },
            onReconnect: () {
              onClose?.call("与服务器断开连接，正在尝试重连");
            },
            onClose: (e) {
              onClose?.call("服务器连接失败$e");
            },
          );
    webScoketUtils?.connect();
  }

  @override
  void heartbeat() {
    var obj = PushFrame();
    obj.payloadType = 'hb';
    webScoketUtils?.sendMessage(obj.writeToBuffer());
  }

  void decodeMessage(Object? data) {
    if (data is! List<int> || data.isEmpty) return;
    final PushFrame frame;
    final Response payloadPackage;
    try {
      frame = PushFrame.fromBuffer(data);
      if (frame.payload.isEmpty) return;
      payloadPackage = Response.fromBuffer(gzip.decode(frame.payload));
    } on FormatException {
      CoreLog.w('忽略损坏的抖音弹幕压缩包');
      return;
    } on InvalidProtocolBufferException {
      CoreLog.w('忽略损坏的抖音弹幕帧');
      return;
    }
    if (payloadPackage.needAck) {
      sendAck(frame.logId, payloadPackage.internalExt);
    }
    final batch = <LiveMessage>[];
    for (var msg in payloadPackage.messagesList) {
      try {
        if (msg.method == 'WebcastChatMessage') {
          batch.add(_buildChatMessage(msg.payload));
        } else if (msg.method == 'WebcastEmojiChatMessage') {
          final emoji = EmoticonParser.douyinEmoji(msg.payload);
          if (emoji != null) batch.add(emoji);
        } else if (msg.method == 'WebcastRoomUserSeqMessage') {
          batch.add(_buildRoomUserSeqMessage(msg.payload));
        }
      } on InvalidProtocolBufferException {
        CoreLog.w('忽略损坏的抖音单条弹幕消息');
      }
    }
    if (batch.isEmpty) return;
    final batchHandler = onMessageBatch;
    if (batchHandler != null) {
      batchHandler(batch);
      return;
    }
    final singleHandler = onMessage;
    if (singleHandler != null) {
      for (final item in batch) {
        singleHandler(item);
      }
    }
  }

  LiveMessage _buildChatMessage(List<int> payload) {
    var chatMessage = ChatMessage.fromBuffer(payload);
    return LiveMessage(
      type: LiveMessageType.chat,
      color: LiveMessageColor.white,
      message: chatMessage.content,
      parts: EmoticonParser.douyin(chatMessage),
      userName: chatMessage.user.nickName,
      userId: chatMessage.user.idStr.isNotEmpty
          ? chatMessage.user.idStr
          : chatMessage.user.id.toString(),
    );
  }

  LiveMessage _buildRoomUserSeqMessage(List<int> payload) {
    var roomUserSeqMessage = RoomUserSeqMessage.fromBuffer(payload);
    return LiveMessage(
      type: LiveMessageType.online,
      data: roomUserSeqMessage.totalUser.toInt(),
      color: LiveMessageColor.white,
      message: "",
      userName: "",
    );
  }

  void unPackWebcastChatMessage(List<int> payload) {
    onMessage?.call(_buildChatMessage(payload));
  }

  void unPackWebcastRoomUserSeqMessage(List<int> payload) {
    onMessage?.call(_buildRoomUserSeqMessage(payload));
  }

  void sendAck(var logId, String internalExt) {
    var obj = PushFrame();
    obj.payloadType = 'ack';
    obj.logId = logId;
    if (internalExt.isNotEmpty) {
      obj.payload = utf8.encode(internalExt);
    }
    webScoketUtils?.sendMessage(obj.writeToBuffer());
  }

  void joinRoom(args) {
    var obj = PushFrame();
    obj.payloadType = 'hb';
    webScoketUtils?.sendMessage(obj.writeToBuffer());
  }

  @override
  Future stop() async {
    _stopped = true;
    _startGeneration++;
    onMessage = null;
    onMessageBatch = null;
    onClose = null;
    onReady = null;
    webScoketUtils?.close();
    webScoketUtils = null;
  }
}
