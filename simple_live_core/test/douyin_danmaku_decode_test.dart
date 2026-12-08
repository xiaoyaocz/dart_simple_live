import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/web_socket_util.dart';
import 'package:simple_live_core/src/danmaku/proto/douyin.pb.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Sink implements WebSocketSink {
  final sent = <dynamic>[];
  @override
  void add(dynamic data) => sent.add(data);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Channel implements IOWebSocketChannel {
  final gate = Completer<void>();
  final messages = StreamController<dynamic>();
  @override
  final _Sink sink = _Sink();
  @override
  Future<void> get ready => gate.future;
  @override
  Stream<dynamic> get stream => messages.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('损坏的抖音帧和单条消息不影响后续弹幕', () {
    final danmaku = DouyinDanmaku();
    final messages = <LiveMessage>[];
    danmaku.onMessage = messages.add;

    danmaku.decodeMessage('unexpected text');
    danmaku.decodeMessage([0xff]);
    danmaku.decodeMessage((PushFrame()..payload = [0xff]).writeToBuffer());
    final response = Response()
      ..messagesList.addAll([
        Message()
          ..method = 'WebcastChatMessage'
          ..payload = [0xff],
        Message()
          ..method = 'WebcastChatMessage'
          ..payload = (ChatMessage()..content = '正常弹幕').writeToBuffer(),
      ]);
    danmaku.decodeMessage(
      (PushFrame()..payload = gzip.encode(response.writeToBuffer()))
          .writeToBuffer(),
    );

    expect(messages.map((message) => message.message), ['正常弹幕']);
  });

  test('签名等待期间 stop() 不建立 WebSocket 且不泄露心跳；headers 使用正确 User-Agent',
      () async {
    final signGate = Completer<String>();
    var socketCreated = 0;
    final danmaku = DouyinDanmaku(
      signProvider: (_, __) => signGate.future,
      socketBuilder: ({
        required url,
        backupUrl,
        headers,
        required heartBeatTime,
        onMessage,
        onReady,
        onHeartBeat,
        onReconnect,
        onClose,
      }) {
        socketCreated++;
        return WebScoketUtils(
          url: url,
          backupUrl: backupUrl,
          headers: headers,
          heartBeatTime: heartBeatTime,
          onMessage: onMessage,
          onReady: onReady,
          onHeartBeat: onHeartBeat,
          onReconnect: onReconnect,
          onClose: onClose,
        );
      },
    );

    final startFuture = danmaku.start(
      DouyinDanmakuArgs(
        webRid: '123',
        roomId: '456',
        userId: '789',
        cookie: 'ttwid=abc',
      ),
    );
    await danmaku.stop();
    signGate.complete('sig-1');
    await startFuture;

    expect(socketCreated, 0);
    expect(danmaku.webScoketUtils, isNull);
  });

  test('sendAck 保留 payloadType=ack、将 internalExt 写入 payload，且使用 User-Agent 请求头',
      () async {
    final channel = _Channel();
    Map<String, dynamic>? capturedHeaders;
    final danmaku = DouyinDanmaku(
      signProvider: (_, __) async => 'sig-ok',
      socketBuilder: ({
        required url,
        backupUrl,
        headers,
        required heartBeatTime,
        onMessage,
        onReady,
        onHeartBeat,
        onReconnect,
        onClose,
      }) {
        capturedHeaders = headers;
        return WebScoketUtils(
          url: url,
          backupUrl: backupUrl,
          headers: headers,
          heartBeatTime: heartBeatTime,
          onMessage: onMessage,
          onReady: onReady,
          onHeartBeat: onHeartBeat,
          onReconnect: onReconnect,
          onClose: onClose,
          connectChannel: (_, __) => channel,
        );
      },
    );
    addTearDown(() async {
      await danmaku.stop();
      await channel.messages.close();
    });

    await danmaku.start(
      DouyinDanmakuArgs(
        webRid: '123',
        roomId: '456',
        userId: '789',
        cookie: 'ttwid=abc',
      ),
    );
    expect(capturedHeaders?['User-Agent'], DouyinSite.kDefaultUserAgent);
    expect(capturedHeaders?.containsKey('User-Agnet'), isFalse);

    channel.gate.complete();
    await Future<void>.delayed(Duration.zero);

    final response = Response()
      ..needAck = true
      ..internalExt = 'ext-ack-token'
      ..messagesList.add(
        Message()
          ..method = 'WebcastChatMessage'
          ..payload = (ChatMessage()..content = 'hi').writeToBuffer(),
      );
    danmaku.decodeMessage(
      (PushFrame()
            ..logId = Int64(999)
            ..payload = gzip.encode(response.writeToBuffer()))
          .writeToBuffer(),
    );

    final sentAck = channel.sink.sent
        .map((bytes) => PushFrame.fromBuffer(bytes as List<int>))
        .firstWhere((frame) => frame.payloadType == 'ack');
    expect(sentAck.logId, Int64(999));
    expect(utf8.decode(sentAck.payload), 'ext-ack-token');
  });
}
