import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dart_quickjs/dart_quickjs.dart';
import 'package:simple_live_core/src/common/core_log.dart';
import 'package:simple_live_core/src/scripts/douyin_sign.dart';

/// Persistent background isolate worker that compiles QuickJS scripts once and
/// handles Douyin `a_bogus` and `signature` evaluations off the UI isolate.
class DouyinSignWorker {
  DouyinSignWorker({
    this.timeout = const Duration(seconds: 4),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final DouyinSignWorker instance = DouyinSignWorker();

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

  /// Pre-spawns the worker isolate and compiles QuickJS scripts eagerly.
  Future<void> warmUp() async {
    try {
      await _sendRequest<void>('warmUp');
    } catch (error) {
      // Warm-up must not block startup, but errors must be recorded in logs.
      CoreLog.error(error);
    }
  }

  /// Evaluates `getABogus(query, userAgent)` in the persistent worker isolate.
  Future<String> abogusAsync(String query, String userAgent) {
    return _sendRequest<String>('abogus', <Object?>[query, userAgent]);
  }

  /// Evaluates `getMSSDKSignature(msStub, userAgent)` in the persistent isolate.
  Future<String> signatureAsync(String msStub, String userAgent) {
    return _sendRequest<String>('signature', <Object?>[msStub, userAgent]);
  }

  Future<T> _sendRequest<T>(
    String op, [
    List<Object?> args = const <Object?>[],
  ]) async {
    final circuitUntil = _circuitOpenUntil;
    if (circuitUntil != null) {
      if (_now().isBefore(circuitUntil)) {
        throw StateError('DouyinSignWorker circuit breaker open');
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
            error: TimeoutException('DouyinSignWorker timed out on $op', timeout),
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

    late final Future<SendPort> future;
    future = _startWorker().whenComplete(() {
      if (identical(_startingFuture, future)) {
        _startingFuture = null;
      }
    });
    _startingFuture = future;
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
                StateError(payload?.toString() ?? 'DouyinSignWorker error'),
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
          error: StateError('DouyinSignWorker isolate exited unexpectedly'),
          recordCrash: true,
        ),
      );
    });

    _errorSub = errorPort.listen((dynamic errorPayload) {
      if (_intentionalStop || !identical(_errorPort, errorPort)) return;
      unawaited(
        _resetWorker(
          error: StateError('DouyinSignWorker isolate error: $errorPayload'),
          recordCrash: true,
        ),
      );
    });

    try {
      spawnCount++;
      final isolate = await Isolate.spawn<SendPort>(
        _douyinSignWorkerMain,
        mainPort.sendPort,
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
        errorsAreFatal: false,
        debugName: 'douyin_sign_worker',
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
      if (firstAt == null || now.difference(firstAt) > const Duration(seconds: 5)) {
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
      error: StateError('DouyinSignWorker disposed'),
      recordCrash: false,
    );
    _circuitOpenUntil = null;
    _consecutiveCrashes = 0;
    _firstCrashAt = null;
  }
}

@pragma('vm:entry-point')
void _douyinSignWorkerMain(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);

  JsRuntime? abogusJs;
  JsRuntime? msSdkJs;
  var abogusEvalCount = 0;
  var msSdkEvalCount = 0;

  JsRuntime ensureAbogusRuntime() {
    final existing = abogusJs;
    if (existing != null && !existing.isDisposed) return existing;
    final runtime = JsRuntime(
      memoryLimit: 8 * 1024 * 1024,
      maxStackSize: 128 * 1024,
    );
    runtime.eval(DouyinSign.kABogus);
    abogusJs = runtime;
    abogusEvalCount = 0;
    return runtime;
  }

  JsRuntime ensureMsSdkRuntime() {
    final existing = msSdkJs;
    if (existing != null && !existing.isDisposed) return existing;
    final runtime = JsRuntime(
      memoryLimit: 12 * 1024 * 1024,
      maxStackSize: 256 * 1024,
    );
    runtime.eval(DouyinSign.kWebMsSDK);
    msSdkJs = runtime;
    msSdkEvalCount = 0;
    return runtime;
  }

  void disposeAllRuntimes() {
    abogusJs?.dispose();
    abogusJs = null;
    msSdkJs?.dispose();
    msSdkJs = null;
  }

  dynamic evalWithStackRetry(
    JsRuntime Function() getRuntime,
    void Function() resetRuntime,
    String code,
  ) {
    try {
      return getRuntime().eval(code);
    } catch (error) {
      if (!error.toString().contains('Maximum call stack size exceeded')) {
        rethrow;
      }
      resetRuntime();
      return getRuntime().eval(code);
    }
  }

  receivePort.listen((dynamic message) {
    if (message is! List || message.length < 2) return;
    final id = message[0];
    final op = message[1];
    if (op == 'dispose') {
      disposeAllRuntimes();
      receivePort.close();
      return;
    }
    if (id is! int) return;

    try {
      if (op == 'warmUp') {
        ensureAbogusRuntime();
        ensureMsSdkRuntime();
        mainSendPort.send(<Object?>[id, true, '']);
        return;
      }

      if (op == 'abogus' && message.length >= 4) {
        final query = message[2]?.toString() ?? '';
        final userAgent = message[3]?.toString() ?? '';
        final raw = evalWithStackRetry(
          ensureAbogusRuntime,
          () {
            abogusJs?.dispose();
            abogusJs = null;
          },
          'getABogus(${jsonEncode(query)}, ${jsonEncode(userAgent)})',
        );
        abogusEvalCount++;
        if (abogusJs != null && abogusEvalCount >= 64) {
          abogusEvalCount = 0;
          abogusJs!.runGC();
        }
        mainSendPort.send(<Object?>[id, true, raw?.toString() ?? '']);
        return;
      }

      if (op == 'signature' && message.length >= 4) {
        final msStub = message[2]?.toString() ?? '';
        final userAgent = message[3]?.toString() ?? '';
        var signature = '';
        for (var attempt = 0; attempt < 24; attempt++) {
          final raw = evalWithStackRetry(
            ensureMsSdkRuntime,
            () {
              msSdkJs?.dispose();
              msSdkJs = null;
            },
            'getMSSDKSignature(${jsonEncode(msStub)}, ${jsonEncode(userAgent)})',
          );
          signature = raw?.toString() ?? '';
          if (signature.isNotEmpty &&
              !signature.contains('-') &&
              !signature.contains('=')) {
            break;
          }
        }
        msSdkEvalCount++;
        if (msSdkJs != null && msSdkEvalCount >= 64) {
          msSdkEvalCount = 0;
          msSdkJs!.runGC();
        }
        mainSendPort.send(<Object?>[id, true, signature]);
        return;
      }

      mainSendPort.send(<Object?>[id, false, 'Unknown operation: $op']);
    } catch (error) {
      if (op == 'abogus' || op == 'warmUp') {
        abogusJs?.dispose();
        abogusJs = null;
      }
      if (op == 'signature' || op == 'warmUp') {
        msSdkJs?.dispose();
        msSdkJs = null;
      }
      mainSendPort.send(<Object?>[id, false, error.toString()]);
    }
  });
}
