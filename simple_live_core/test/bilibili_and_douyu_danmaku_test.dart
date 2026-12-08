import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/binary_writer.dart';
import 'package:test/test.dart';

/// Builds a valid RFC 7932 uncompressed Brotli stream:
/// block 1 (WBITS=16, ISLAST=0, ISUNCOMPRESSED=1) + trailing empty last block (0x03).
List<int> _encodeUncompressedBrotli(List<int> raw) {
  final n = raw.length;
  assert(n >= 1 && n <= 65536);
  final hdr = 0x100000 | ((n - 1) << 4);
  return <int>[hdr & 0xff, (hdr >> 8) & 0xff, (hdr >> 16) & 0xff, ...raw, 0x03];
}

List<int> _encodeBiliPacket({
  required int protocolVersion,
  required int operation,
  required List<int> body,
}) {
  final writer = BinaryWriter(<int>[]);
  writer.writeInt(16 + body.length, 4);
  writer.writeInt(16, 2);
  writer.writeInt(protocolVersion, 2);
  writer.writeInt(operation, 4);
  writer.writeInt(1, 4);
  writer.writeBytes(body);
  return writer.buffer;
}

List<int> _danmuJsonPacket(String text, {String user = 'u'}) {
  final payload = jsonEncode(<String, dynamic>{
    'cmd': 'DANMU_MSG',
    'info': <dynamic>[
      <dynamic>[0, 1, 25, 16777215],
      text,
      <dynamic>[1001, user],
    ],
  });
  return _encodeBiliPacket(
    protocolVersion: 0,
    operation: 5,
    body: utf8.encode(payload),
  );
}

void main() {
  setUp(() {
    CoreLog.enableLog = false;
  });

  group('BiliBiliDanmaku binary framing and batching', () {
    test('decodes concatenated packets inside brotli and zlib payloads into one batch',
        () {
      final danmaku = BiliBiliDanmaku();
      final batches = <List<LiveMessage>>[];
      final singles = <LiveMessage>[];
      danmaku.onMessageBatch = batches.add;
      danmaku.onMessage = singles.add;

      final inner = <int>[
        ..._danmuJsonPacket('第一条\u0001含控制符消息', user: 'alice'),
        ..._danmuJsonPacket('第二条正常消息', user: 'bob'),
      ];
      final brotliFrame = _encodeBiliPacket(
        protocolVersion: 3,
        operation: 5,
        body: _encodeUncompressedBrotli(inner),
      );
      danmaku.decodeMessage(brotliFrame);

      expect(singles, isEmpty);
      expect(batches.length, 1);
      expect(batches.single.map((m) => m.message), [
        '第一条\u0001含控制符消息',
        '第二条正常消息',
      ]);

      batches.clear();
      final zlibFrame = _encodeBiliPacket(
        protocolVersion: 2,
        operation: 5,
        body: zlib.encode(inner),
      );
      danmaku.decodeMessage(zlibFrame);
      expect(batches.single.length, 2);
    });

    test('emits heartbeat popularity and ignores truncated/corrupt frames safely',
        () {
      final danmaku = BiliBiliDanmaku();
      final batches = <List<LiveMessage>>[];
      danmaku.onMessageBatch = batches.add;

      final popWriter = BinaryWriter(<int>[])..writeInt(4321, 4);
      final popPacket = _encodeBiliPacket(
        protocolVersion: 1,
        operation: 3,
        body: popWriter.buffer,
      );
      danmaku.decodeMessage(popPacket);
      expect(batches.single.single.type, LiveMessageType.online);
      expect(batches.single.single.data, 4321);

      batches.clear();
      danmaku.decodeMessage(Uint8List.fromList([0, 0, 0, 5, 0, 16, 0, 0]));
      expect(batches, isEmpty);
    });
  });

  group('DouyuDanmaku multi-packet frame batching', () {
    test('decodes all coalesced packets inside one WS frame into one batch', () {
      final danmaku = DouyuDanmaku();
      final batches = <List<LiveMessage>>[];
      final singles = <LiveMessage>[];
      danmaku.onMessageBatch = batches.add;
      danmaku.onMessage = singles.add;

      final p1 = danmaku.serializeDouyu(
        'type@=chatmsg/uid@=1/nn@=user1/txt@=第一句/dms@=1/col@=0/',
      );
      final p2 = danmaku.serializeDouyu(
        'type@=chatmsg/uid@=2/nn@=user2/txt@=第二句/dms@=1/col@=1/',
      );
      final coalesced = <int>[...p1, ...p2];

      danmaku.decodeMessage(coalesced);

      expect(singles, isEmpty);
      expect(batches.length, 1);
      expect(batches.single.map((m) => m.message), ['第一句', '第二句']);
    });
  });
}
