import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dart_quickjs/dart_quickjs.dart';
import 'package:simple_live_core/src/common/core_log.dart';
import 'package:simple_live_core/src/scripts/douyu_sign.dart';

/// Persistent background isolate worker that preloads CryptoJS once and
/// evaluates Douyu `ub98484234` signatures off the UI isolate.
class DouyuSignWorker {
  DouyuSignWorker({
    this.timeout = const Duration(seconds: 4),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final DouyuSignWorker instance = DouyuSignWorker();

  final Duration timeout;
  final DateTime Function() _now;

  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _mainPort;
  ReceivePort? _exitPort;
  ReceivePort? _errorPort;
  StreamSubscription<dynamic>? _mainSub;
  StreamSubscription<dynamic>? _exitSub;
  StreamSubscription<dynamic>? _errorSub;
  Future<SendPort>? _startingFuture;
  Completer<SendPort>? _readyCompleter;

  int _nextRequestId = 1;
  final Map<int, Completer<String>> _pending = <int, Completer<String>>{};

  int _consecutiveCrashes = 0;
  DateTime? _firstCrashAt;
  DateTime? _circuitOpenUntil;
  DateTime? _lastProgressAt;
  bool _intentionalStop = false;

  int spawnCount = 0;
  bool get isRunning => _isolate != null && _sendPort != null;

  /// Pre-spawns the worker isolate and compiles CryptoJS eagerly.
  Future<void> warmUp() async {
    try {
      await _sendRequest<void>('warmUp');
    } catch (error) {
      CoreLog.error(error);
    }
  }

  /// Evaluates `ub98484234(rid, did, time)` inside the persistent worker isolate.
  Future<String> getSign(String html, String rid) {
    return _sendRequest<String>('sign', <Object?>[html, rid]);
  }

  Future<T> _sendRequest<T>(
    String op, [
    List<Object?> args = const <Object?>[],
  ]) async {
    final circuitUntil = _circuitOpenUntil;
    if (circuitUntil != null) {
      if (_now().isBefore(circuitUntil)) {
        throw StateError('DouyuSignWorker circuit breaker open');
      }
      _circuitOpenUntil = null;
      _consecutiveCrashes = 0;
      _firstCrashAt = null;
    }

    final port = await _ensureStarted().timeout(timeout);
    final id = _nextRequestId++;
    final completer = Completer<String>();
    _pending[id] = completer;

    try {
      port.send(<Object?>[id, op, ...args]);
    } catch (error) {
      _pending.remove(id);
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    try {
      final result = await completer.future.timeout(timeout);
      _consecutiveCrashes = 0;
      _firstCrashAt = null;
      return result as T;
    } on TimeoutException {
      _pending.remove(id);
      final lastProgress = _lastProgressAt;
      final workerAppearsStalled = _pending.isEmpty ||
          lastProgress == null ||
          _now().difference(lastProgress) >= timeout;
      if (workerAppearsStalled) {
        unawaited(
          _resetWorker(
            error: TimeoutException('DouyuSignWorker timed out on $op', timeout),
            recordCrash: false,
          ),
        );
      }
      rethrow;
    } catch (error) {
      _pending.remove(id);
      rethrow;
    }
  }

  Future<SendPort> _ensureStarted() {
    final existing = _sendPort;
    if (existing != null && _isolate != null) {
      return Future<SendPort>.value(existing);
    }
    final starting = _startingFuture;
    if (starting != null) return starting;

    final future = _startWorker();
    _startingFuture = future;
    future.whenComplete(() {
      if (identical(_startingFuture, future)) {
        _startingFuture = null;
      }
    });
    return future;
  }

  Future<SendPort> _startWorker() async {
    _intentionalStop = false;
    final mainPort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();
    final readyCompleter = Completer<SendPort>();

    _mainPort = mainPort;
    _exitPort = exitPort;
    _errorPort = errorPort;
    _readyCompleter = readyCompleter;

    _mainSub = mainPort.listen((dynamic message) {
      if (message is SendPort) {
        _sendPort = message;
        _lastProgressAt = _now();
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message);
        }
        return;
      }
      if (message is List && message.length >= 3) {
        _lastProgressAt = _now();
        final id = message[0];
        final ok = message[1] == true;
        final payload = message[2];
        if (id is int) {
          final completer = _pending.remove(id);
          if (completer != null && !completer.isCompleted) {
            if (ok) {
              completer.complete(payload?.toString() ?? '');
            } else {
              completer.completeError(
                StateError(payload?.toString() ?? 'DouyuSignWorker error'),
              );
            }
          }
        }
      }
    });

    _exitSub = exitPort.listen((_) {
      if (_intentionalStop || !identical(_exitPort, exitPort)) return;
      unawaited(
        _resetWorker(
          error: StateError('DouyuSignWorker isolate exited unexpectedly'),
          recordCrash: true,
        ),
      );
    });

    _errorSub = errorPort.listen((dynamic errorPayload) {
      if (_intentionalStop || !identical(_errorPort, errorPort)) return;
      unawaited(
        _resetWorker(
          error: StateError('DouyuSignWorker isolate error: $errorPayload'),
          recordCrash: true,
        ),
      );
    });

    try {
      spawnCount++;
      final isolate = await Isolate.spawn<SendPort>(
        _douyuSignWorkerMain,
        mainPort.sendPort,
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
        errorsAreFatal: false,
        debugName: 'douyu_sign_worker',
      );
      _isolate = isolate;
      return await readyCompleter.future.timeout(timeout);
    } catch (error) {
      if (!readyCompleter.isCompleted) {
        readyCompleter.completeError(error);
      }
      await _resetWorker(error: error, recordCrash: false);
      rethrow;
    }
  }

  Future<void> _resetWorker({
    required Object error,
    required bool recordCrash,
  }) async {
    if (recordCrash && !_intentionalStop) {
      final now = _now();
      final firstAt = _firstCrashAt;
      if (firstAt == null ||
          now.difference(firstAt) > const Duration(seconds: 5)) {
        _firstCrashAt = now;
        _consecutiveCrashes = 1;
      } else {
        _consecutiveCrashes++;
      }
      if (_consecutiveCrashes >= 3) {
        _circuitOpenUntil = now.add(const Duration(seconds: 30));
      }
    }

    final isolate = _isolate;
    _isolate = null;
    _sendPort = null;
    _lastProgressAt = null;

    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(error);
    }

    if (_pending.isNotEmpty) {
      final pendingCopy = List<Completer<String>>.from(_pending.values);
      _pending.clear();
      for (final c in pendingCopy) {
        if (!c.isCompleted) {
          c.completeError(error);
        }
      }
    }

    await _mainSub?.cancel();
    _mainSub = null;
    await _exitSub?.cancel();
    _exitSub = null;
    await _errorSub?.cancel();
    _errorSub = null;

    _mainPort?.close();
    _mainPort = null;
    _exitPort?.close();
    _exitPort = null;
    _errorPort?.close();
    _errorPort = null;

    isolate?.kill(priority: Isolate.immediate);
  }

  /// Shuts down the persistent worker isolate and releases all ports.
  Future<void> dispose() async {
    _intentionalStop = true;
    final sendPort = _sendPort;
    if (sendPort != null) {
      try {
        sendPort.send(const <Object?>[-1, 'dispose']);
      } catch (_) {}
    }
    await _resetWorker(
      error: StateError('DouyuSignWorker disposed'),
      recordCrash: false,
    );
    _circuitOpenUntil = null;
    _consecutiveCrashes = 0;
    _firstCrashAt = null;
  }
}

@pragma('vm:entry-point')
void _douyuSignWorkerMain(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);

  JsRuntime? cryptoRuntime;
  var evalCount = 0;

  JsRuntime ensureRuntime() {
    final existing = cryptoRuntime;
    if (existing != null && !existing.isDisposed) return existing;
    final runtime = JsRuntime(
      memoryLimit: 8 * 1024 * 1024,
      maxStackSize: 512 * 1024,
    );
    runtime.eval(DouyuSign.kCryptoJs);
    cryptoRuntime = runtime;
    evalCount = 0;
    return runtime;
  }

  dynamic evalWithStackRetry(String code) {
    try {
      return ensureRuntime().eval(code);
    } catch (error) {
      if (!error.toString().contains('Maximum call stack size exceeded')) {
        rethrow;
      }
      // Dart isolates can hop OS worker threads between ReceivePort turns;
      // recreating the runtime refreshes QuickJS's stack top on this thread.
      cryptoRuntime?.dispose();
      cryptoRuntime = null;
      return ensureRuntime().eval(code);
    }
  }

  receivePort.listen((dynamic message) {
    if (message is! List || message.length < 2) return;
    final id = message[0];
    final op = message[1];
    if (op == 'dispose') {
      cryptoRuntime?.dispose();
      cryptoRuntime = null;
      receivePort.close();
      return;
    }
    if (id is! int) return;

    try {
      if (op == 'warmUp') {
        ensureRuntime();
        mainSendPort.send(<Object?>[id, true, '']);
        return;
      }

      if (op == 'sign' && message.length >= 4) {
        final html = message[2]?.toString() ?? '';
        final rid = message[3]?.toString() ?? '';
        const did = '10000000000000000000000000001501';
        final time = (DateTime.now().millisecondsSinceEpoch / 1000).round();
        // Evaluate room script inside an isolated IIFE so per-room helpers
        // never leak across calls while keeping CryptoJS precompiled once.
        final raw = evalWithStackRetry(
          '(function(){$html\nreturn ub98484234(${jsonEncode(rid)},${jsonEncode(did)},${jsonEncode('$time')});})()',
        );
        final runtime = cryptoRuntime;
        evalCount++;
        if (runtime != null && evalCount >= 32) {
          evalCount = 0;
          runtime.runGC();
        }
        mainSendPort.send(<Object?>[id, true, raw?.toString() ?? '']);
        return;
      }

      mainSendPort.send(<Object?>[id, false, 'Unknown operation: $op']);
    } catch (error) {
      cryptoRuntime?.dispose();
      cryptoRuntime = null;
      mainSendPort.send(<Object?>[id, false, error.toString()]);
    }
  });
}
