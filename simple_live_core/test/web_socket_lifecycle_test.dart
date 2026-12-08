import 'dart:async';
import 'package:simple_live_core/src/common/web_socket_util.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Sink implements WebSocketSink {
  int closes = 0;
  final sent = <dynamic>[];
  @override
  void add(dynamic data) => sent.add(data);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async { closes++; }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
class _Channel implements IOWebSocketChannel {
  final gate = Completer<void>();
  final messages = StreamController<dynamic>();
  @override
  final sink = _Sink();
  @override
  Future<void> get ready => gate.future;
  @override
  Stream<dynamic> get stream => messages.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('closing during handshake ignores late failure instead of retrying', () async {
    final channels = <_Channel>[];
    var closed = 0;
    final socket = WebScoketUtils(url: 'wss://primary.test', backupUrl: 'wss://backup.test', heartBeatTime: 1000,
      onClose: (_) => closed++, connectChannel: (_, __) { final channel = _Channel(); channels.add(channel); return channel; });
    addTearDown(socket.close);
    socket.connect();
    socket.close();
    channels.first.gate.completeError(StateError('late handshake failure'));
    await flush();
    expect(channels, hasLength(1));
    expect(socket.status, SocketStatus.closed);
    expect(closed, 0);
    expect(socket.reconnectTimer, isNull);
  });
  test('closing during handshake ignores late success without timers or callbacks', () async {
    final channel = _Channel(); var ready = 0;
    final socket = WebScoketUtils(url: 'wss://primary.test', heartBeatTime: 1000,
      onReady: () => ready++, connectChannel: (_, __) => channel);
    addTearDown(socket.close);
    socket.connect(); socket.close(); channel.gate.complete();
    await flush();
    expect(socket.status, SocketStatus.closed);
    expect(ready, 0);
    expect(socket.heartBeatTimer, isNull);
    expect(channel.messages.hasListener, isFalse);
  });
  test('superseded handshake cannot attach listeners to the newer socket', () async {
    final channels = <_Channel>[]; var ready = 0;
    final socket = WebScoketUtils(url: 'wss://primary.test', heartBeatTime: 1000,
      onReady: () => ready++, connectChannel: (_, __) { final channel = _Channel(); channels.add(channel); return channel; });
    addTearDown(socket.close);
    socket.connect(); socket.connect();
    channels.first.gate.complete(); await flush();
    expect(ready, 0);
    expect(channels.last.messages.hasListener, isFalse);
    channels.last.gate.complete(); await flush();
    expect(ready, 1);
    expect(channels.last.messages.hasListener, isTrue);
  });
  test('onReady may close synchronously without starting a heartbeat', () async {
    final channel = _Channel(); late WebScoketUtils socket;
    socket = WebScoketUtils(url: 'wss://primary.test', heartBeatTime: 1000,
      onReady: () => socket.close(), connectChannel: (_, __) => channel);
    addTearDown(socket.close);
    socket.connect(); channel.gate.complete(); await flush();
    expect(socket.status, SocketStatus.closed);
    expect(socket.heartBeatTimer, isNull);
  });
  test('primary failure still tries backup and delivers active messages', () async {
    final channels = <_Channel>[]; final urls = <String>[]; final messages = <dynamic>[];
    final socket = WebScoketUtils(url: 'wss://primary.test', backupUrl: 'wss://backup.test', heartBeatTime: 1000,
      onMessage: messages.add, connectChannel: (url, _) { urls.add(url); final channel = _Channel(); channels.add(channel); return channel; });
    addTearDown(socket.close);
    socket.connect(); channels.first.gate.completeError(StateError('primary failed')); await flush();
    expect(urls, ['wss://primary.test', 'wss://backup.test']);
    channels.last.gate.complete(); await flush();
    channels.last.messages.add('message'); await flush();
    expect(messages, ['message']);
    expect(socket.status, SocketStatus.connected);
    expect(socket.heartBeatTimer?.isActive, isTrue);
  });

  test('onError retries up to maxReconnectTime with backoff and resets on message',
      () async {
    final channels = <_Channel>[];
    final reconnectEvents = <int>[];
    final closes = <String>[];
    final delays = <Duration>[];
    final socket = WebScoketUtils(
      url: 'wss://primary.test',
      heartBeatTime: 5000,
      onReconnect: () => reconnectEvents.add(1),
      onClose: closes.add,
      reconnectDelayBuilder: (attempt) {
        final d = Duration(milliseconds: 10 * attempt);
        delays.add(d);
        return d;
      },
      connectChannel: (_, __) {
        final channel = _Channel();
        channels.add(channel);
        return channel;
      },
    );
    socket.maxReconnectTime = 2;
    addTearDown(socket.close);

    socket.connect();
    channels.first.gate.complete();
    await flush();

    // Inject stream error -> schedules reconnect #1 instead of permanently stopping.
    channels.first.messages.addError(StateError('network blip'));
    await flush();
    expect(reconnectEvents.length, 1);
    expect(closes, isEmpty);
    expect(socket.reconnectTime, 1);
    expect(delays.last, const Duration(milliseconds: 10));

    // Wait for reconnect #1 to succeed and receive a message -> reconnectTime resets to 0.
    await Future<void>.delayed(const Duration(milliseconds: 25));
    channels.last.gate.complete();
    await flush();
    channels.last.messages.add('recovered');
    await flush();
    expect(socket.reconnectTime, 0);

    // Exhaust retries: initial error -> #1 -> fail -> #2 -> fail -> exhausted.
    var cursor = channels.length;
    channels.last.messages.addError(StateError('drop-0'));
    await flush();

    while (closes.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 35));
      if (cursor >= channels.length) break;
      while (cursor < channels.length) {
        final c = channels[cursor++];
        if (!c.gate.isCompleted) {
          c.gate.completeError(StateError('hs-$cursor'));
          await flush();
        }
      }
    }
    expect(closes.any((msg) => msg.contains('重连超过最大次数')), isTrue);
  });

  test('close() during reconnect backoff cancels scheduled reconnect timer',
      () async {
    final channels = <_Channel>[];
    final socket = WebScoketUtils(
      url: 'wss://primary.test',
      heartBeatTime: 5000,
      reconnectDelayBuilder: (_) => const Duration(milliseconds: 30),
      connectChannel: (_, __) {
        final channel = _Channel();
        channels.add(channel);
        return channel;
      },
    );
    addTearDown(socket.close);

    socket.connect();
    channels.first.gate.complete();
    await flush();
    channels.first.messages.addError(StateError('blip'));
    await flush();
    expect(socket.reconnectTimer, isNotNull);

    socket.close();
    expect(socket.reconnectTimer, isNull);
    final countAfterClose = channels.length;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(channels.length, countAfterClose);
  });
}
