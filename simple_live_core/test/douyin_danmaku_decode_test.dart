import 'dart:io';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/danmaku/proto/douyin.pb.dart';
import 'package:test/test.dart';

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
}
