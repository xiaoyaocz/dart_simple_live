import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:http2/http2.dart';
import 'package:simple_live_core/src/common/core_error.dart';

import 'adaptive_http2_adapter.dart';
import 'custom_interceptor.dart';

export 'adaptive_http2_adapter.dart' show kDefaultHttp2Hosts;

Duration? parseRetryAfter(Headers? headers, {DateTime? now}) {
  final raw = headers?.value('retry-after')?.trim();
  if (raw == null || raw.isEmpty) return null;
  final seconds = int.tryParse(raw);
  if (seconds != null) {
    return seconds <= 0 ? Duration.zero : Duration(seconds: seconds);
  }
  try {
    final target = io.HttpDate.parse(raw);
    final diff = target.difference(now ?? DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  } on FormatException {
    return null;
  }
}

bool _isRecoverableIoError(Object? error) =>
    error is io.SocketException ||
    error is io.HttpException ||
    error is io.HandshakeException ||
    error is io.TlsException ||
    error is TimeoutException ||
    error is TransportException;

CoreError classifyNetworkError(String method, Object error) {
  if (error is CoreError) return error;
  if (error is TimeoutException) {
    return CoreError(
      '发送$method请求超时（TimeoutException）',
      kind: CoreErrorKind.timeout,
      cause: error,
    );
  }
  if (error is io.HandshakeException || error is io.TlsException) {
    return CoreError(
      'TLS安全连接失败（${error.runtimeType}）',
      kind: CoreErrorKind.connection,
      cause: error,
    );
  }
  if (error is io.SocketException || error is io.HttpException) {
    return CoreError(
      '发送$method请求失败（${error.runtimeType}）',
      kind: CoreErrorKind.connection,
      cause: error,
    );
  }
  if (error is FormatException) {
    return CoreError(
      error.message.isNotEmpty ? error.message : '数据解析失败',
      kind: CoreErrorKind.parse,
      cause: error,
    );
  }
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.cancel:
        return CoreError(
          '已取消$method请求（cancel）',
          kind: CoreErrorKind.cancelled,
          cause: error,
        );
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return CoreError(
          '发送$method请求超时（${error.type.name}）',
          kind: CoreErrorKind.timeout,
          cause: error,
        );
      case DioExceptionType.connectionError:
      case DioExceptionType.badCertificate:
        return CoreError(
          '发送$method请求失败（${error.type.name}）',
          kind: CoreErrorKind.connection,
          cause: error,
        );
      case DioExceptionType.badResponse:
        final statusCode = error.response?.statusCode ?? 0;
        final retryAfter = parseRetryAfter(error.response?.headers);
        final msg = error.message ?? '';
        return CoreError(
          msg,
          statusCode: statusCode,
          retryAfter: retryAfter,
          cause: error,
        );
      case DioExceptionType.unknown:
        final inner = error.error;
        if (inner is CoreError) return inner;
        if (inner is TimeoutException) {
          return CoreError(
            '发送$method请求超时（TimeoutException）',
            kind: CoreErrorKind.timeout,
            cause: error,
          );
        }
        if (inner is FormatException) {
          return CoreError(
            inner.message.isNotEmpty ? inner.message : '数据解析失败',
            kind: CoreErrorKind.parse,
            cause: error,
          );
        }
        if (_isRecoverableIoError(inner)) {
          return CoreError(
            '发送$method请求失败（${inner.runtimeType}）',
            kind: CoreErrorKind.connection,
            cause: error,
          );
        }
        return CoreError(
          '发送$method请求失败（${error.type.name}）',
          kind: CoreErrorKind.unknown,
          cause: error,
        );
    }
  }
  return CoreError(
    '发送$method请求失败（${error.runtimeType}）',
    cause: error,
  );
}

class HttpClient {
  static HttpClient? _httpUtil;

  static HttpClient get instance {
    _httpUtil ??= HttpClient();
    return _httpUtil!;
  }

  int defaultMaxRetries = 1;
  Duration retryBaseDelay = const Duration(milliseconds: 250);
  Duration maxRetryAfterWait = const Duration(seconds: 3);
  final math.Random _jitterRandom = math.Random();

  late Dio dio;
  HttpClient() {
    dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
      ),
    );
    dio.httpClientAdapter = createTunedIoAdapter();
    dio.interceptors.add(CustomInterceptor());
  }

  /// 在应用运行时启用指定白名单主机的 HTTP/2 多路复用，支持代理条件判断。
  void enableHttp2({
    bool Function(Uri uri)? shouldUseHttp2,
    Set<String>? http2Hosts,
  }) {
    final previous = dio.httpClientAdapter;
    dio.httpClientAdapter = AdaptiveHttp2Adapter(
      http1Adapter: createTunedIoAdapter(),
      http2Hosts: http2Hosts ?? kDefaultHttp2Hosts,
      shouldUseHttp2: shouldUseHttp2,
    );
    previous.close();
  }

  /// 网络重连或切换网络环境时重建底层连接池，清理半开失效连接。
  void resetConnections() {
    final adapter = dio.httpClientAdapter;
    if (adapter is AdaptiveHttp2Adapter) {
      adapter.resetConnections();
      return;
    }
    if (adapter is IOHttpClientAdapter) {
      dio.httpClientAdapter = createTunedIoAdapter();
      adapter.close(force: true);
    }
  }

  /// 并发预热常用直播平台域名的 DNS、TLS 与 HTTP/2 / Keep-Alive 连接。
  Future<void> warmupConnections(
    Iterable<Uri> uris, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    await Future.wait(
      uris.map((uri) async {
        try {
          await dio
              .headUri(
                uri,
                options: Options(
                  sendTimeout: timeout,
                  receiveTimeout: timeout,
                  validateStatus: (_) => true,
                ),
              )
              .timeout(timeout);
        } catch (_) {
          // 预热失败静默忽略，不影响正常请求路径。
        }
      }),
    );
  }

  bool _isRetryableReadError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return true;
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode ?? 0;
        // 444 由抖音访客 Cookie 刷新链路显式接管，不在底层盲目重试；
        // 400/401/403/404/410 属于永久性错误，不重试。
        return status == 429 || status == 502 || status == 503 || status == 504;
      case DioExceptionType.unknown:
        // 仅当 unknown 明确包装了底层 Socket/HTTP/TLS/超时传输异常时重连，
        // 不重试 bare unknown（error == null），保留上层站点精确回退契约。
        return _isRecoverableIoError(error.error);
      case DioExceptionType.cancel:
      case DioExceptionType.badCertificate:
      case DioExceptionType.transformTimeout:
        return false;
    }
  }

  Duration _computeRetryDelay(int attempt, DioException error) {
    final multiplier = 1 << attempt;
    final exponential = Duration(
      milliseconds: retryBaseDelay.inMilliseconds * multiplier,
    );
    final jitter = Duration(milliseconds: _jitterRandom.nextInt(31));
    var delay = exponential + jitter;
    final retryAfter = parseRetryAfter(error.response?.headers);
    if (retryAfter != null && retryAfter > delay) {
      delay = retryAfter > maxRetryAfterWait ? maxRetryAfterWait : retryAfter;
    }
    return delay;
  }

  Future<void> _waitForRetry(Duration delay, CancelToken? cancel) async {
    if (delay <= Duration.zero) return;
    if (cancel == null) {
      await Future<void>.delayed(delay);
      return;
    }
    if (cancel.isCancelled) {
      throw cancel.cancelError!;
    }
    await Future.any<void>([
      Future<void>.delayed(delay),
      cancel.whenCancel.then<void>((_) {}, onError: (_) {}),
    ]);
    if (cancel.isCancelled) {
      throw cancel.cancelError!;
    }
  }

  // Replay only safe reads within bounded attempts on recoverable transport/5xx/429 errors.
  // Never replay POST, auth/permanent rejections, or requests cancelled during backoff.
  Future<Response<dynamic>> _read(
    Future<Response<dynamic>> Function() request,
    CancelToken? cancel, {
    bool allowRetry = true,
    int? maxRetries,
  }) async {
    final retries = allowRetry ? (maxRetries ?? defaultMaxRetries) : 0;
    for (var attempt = 0;; attempt++) {
      try {
        return await request();
      } on DioException catch (error) {
        if (attempt >= retries ||
            !_isRetryableReadError(error) ||
            cancel?.isCancelled == true) {
          rethrow;
        }
        await _waitForRetry(_computeRetryDelay(attempt, error), cancel);
      }
    }
  }

  /// Get请求，返回String
  /// * [url] 请求链接
  /// * [queryParameters] 请求参数
  /// * [cancel] 任务取消Token
  Future<String> getText(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
    Duration? receiveTimeout,
    Duration? sendTimeout,
    bool allowRetry = true,
    int? maxRetries,
  }) async {
    try {
      queryParameters ??= {};
      header ??= {};
      var result = await _read(
        () => dio.get(
          url,
          queryParameters: queryParameters,
          options: Options(
            responseType: ResponseType.plain,
            headers: header,
            receiveTimeout: receiveTimeout,
            sendTimeout: sendTimeout,
          ),
          cancelToken: cancel,
        ),
        cancel,
        allowRetry: allowRetry,
        maxRetries: maxRetries,
      );
      return result.data;
    } catch (e) {
      throw classifyNetworkError('GET', e);
    }
  }

  /// 流式 Get 请求，按字节上限和分段超时截断读取，避免巨型 HTML 撑爆耗时与内存。
  Future<String> getTextBounded(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    int maxBytes = 1536 * 1024,
    Duration connectTimeout = const Duration(seconds: 2),
    Duration receiveTimeout = const Duration(seconds: 2),
    Duration totalTimeout = const Duration(seconds: 4),
    CancelToken? cancel,
  }) async {
    if (maxBytes <= 0) return '';
    if (cancel?.isCancelled == true) {
      throw CoreError('发送GET请求失败（cancel）');
    }

    final localCancel = CancelToken();
    if (cancel != null) {
      unawaited(
        cancel.whenCancel.then((_) {
          if (!localCancel.isCancelled) localCancel.cancel();
        }, onError: (_) {}),
      );
    }

    try {
      final startedAt = DateTime.now();
      final result = await dio
          .get<dynamic>(
            url,
            queryParameters: queryParameters ?? {},
            options: Options(
              responseType: ResponseType.stream,
              headers: header ?? {},
              receiveTimeout: receiveTimeout,
              sendTimeout: connectTimeout,
            ),
            cancelToken: localCancel,
          )
          .timeout(connectTimeout);

      final data = result.data;
      if (data is String) {
        final encoded = utf8.encode(data);
        if (encoded.length <= maxBytes) return data;
        return utf8.decode(encoded.sublist(0, maxBytes), allowMalformed: true);
      }
      if (data is List<int>) {
        final bounded =
            data.length <= maxBytes ? data : data.sublist(0, maxBytes);
        return utf8.decode(bounded, allowMalformed: true);
      }
      if (data is! ResponseBody) {
        return data?.toString() ?? '';
      }

      final elapsed = DateTime.now().difference(startedAt);
      final remainingTotal = totalTimeout - elapsed;
      if (remainingTotal <= Duration.zero) {
        if (!localCancel.isCancelled) localCancel.cancel('total_timeout');
        throw TimeoutException('GET stream total budget exhausted', totalTimeout);
      }

      return await _readBoundedResponseStream(
        data.stream,
        maxBytes: maxBytes,
        receiveTimeout: receiveTimeout,
        totalTimeout: remainingTotal,
        cancelToken: localCancel,
      );
    } on CoreError {
      rethrow;
    } on TimeoutException catch (e) {
      if (!localCancel.isCancelled) localCancel.cancel('timeout');
      throw classifyNetworkError('GET', e);
    } catch (e) {
      throw classifyNetworkError('GET', e);
    }
  }

  Future<String> _readBoundedResponseStream(
    Stream<Uint8List> stream, {
    required int maxBytes,
    required Duration receiveTimeout,
    required Duration totalTimeout,
    required CancelToken cancelToken,
  }) {
    final completer = Completer<String>();
    final builder = BytesBuilder(copy: false);
    StreamSubscription<Uint8List>? subscription;
    Timer? totalTimer;
    Timer? chunkTimer;

    void finishOk() {
      if (completer.isCompleted) return;
      totalTimer?.cancel();
      chunkTimer?.cancel();
      final bytes = builder.takeBytes();
      final sliced =
          bytes.length > maxBytes ? bytes.sublist(0, maxBytes) : bytes;
      completer.complete(utf8.decode(sliced, allowMalformed: true));
    }

    void finishError(Object error, StackTrace stackTrace) {
      if (completer.isCompleted) return;
      totalTimer?.cancel();
      chunkTimer?.cancel();
      completer.completeError(error, stackTrace);
    }

    void resetChunkTimer() {
      chunkTimer?.cancel();
      chunkTimer = Timer(receiveTimeout, () {
        unawaited(subscription?.cancel());
        if (!cancelToken.isCancelled) cancelToken.cancel('receive_timeout');
        finishError(
          TimeoutException('GET stream receive timeout', receiveTimeout),
          StackTrace.current,
        );
      });
    }

    totalTimer = Timer(totalTimeout, () {
      unawaited(subscription?.cancel());
      if (!cancelToken.isCancelled) cancelToken.cancel('total_timeout');
      finishError(
        TimeoutException('GET stream total timeout', totalTimeout),
        StackTrace.current,
      );
    });
    resetChunkTimer();

    subscription = stream.listen(
      (chunk) {
        if (completer.isCompleted) return;
        resetChunkTimer();
        final remaining = maxBytes - builder.length;
        if (chunk.length >= remaining) {
          if (remaining > 0) {
            builder.add(chunk.sublist(0, remaining));
          }
          unawaited(subscription?.cancel());
          if (!cancelToken.isCancelled) {
            cancelToken.cancel('max_bytes_reached');
          }
          finishOk();
          return;
        }
        builder.add(chunk);
      },
      onDone: finishOk,
      onError: (Object error, StackTrace stackTrace) {
        if (builder.length >= maxBytes ||
            (error is DioException &&
                error.type == DioExceptionType.cancel &&
                builder.length > 0)) {
          finishOk();
          return;
        }
        finishError(error, stackTrace);
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  /// Get请求，返回Map
  /// * [url] 请求链接
  /// * [queryParameters] 请求参数
  /// * [cancel] 任务取消Token
  Future<dynamic> getJson(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
    Duration? receiveTimeout,
    Duration? sendTimeout,
    bool allowRetry = true,
    int? maxRetries,
  }) async {
    try {
      queryParameters ??= {};
      header ??= {};
      var result = await _read(
        () => dio.get(
          url,
          queryParameters: queryParameters,
          options: Options(
            responseType: ResponseType.json,
            headers: header,
            receiveTimeout: receiveTimeout,
            sendTimeout: sendTimeout,
          ),
          cancelToken: cancel,
        ),
        cancel,
        allowRetry: allowRetry,
        maxRetries: maxRetries,
      );
      return result.data;
    } catch (e) {
      throw classifyNetworkError('GET', e);
    }
  }

  /// Post请求，返回Map
  /// * [url] 请求链接
  /// * [queryParameters] 请求参数
  /// * [data] 内容
  /// * [cancel] 任务取消Token
  Future<dynamic> postJson(
    String url, {
    Map<String, dynamic>? queryParameters,
    dynamic data,
    Map<String, dynamic>? header,
    bool formUrlEncoded = false,
    CancelToken? cancel,
  }) async {
    try {
      queryParameters ??= {};
      header ??= {};
      data ??= {};
      var result = await dio.post(
        url,
        queryParameters: queryParameters,
        data: data,
        options: Options(
          responseType: ResponseType.json,
          headers: header,
          contentType:
              formUrlEncoded ? Headers.formUrlEncodedContentType : null,
        ),
        cancelToken: cancel,
      );
      return result.data;
    } catch (e) {
      throw classifyNetworkError('POST', e);
    }
  }

  /// Head请求，返回Response
  /// * [url] 请求链接
  /// * [queryParameters] 请求参数
  /// * [cancel] 任务取消Token
  Future<Response> head(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? header,
    CancelToken? cancel,
    Duration? receiveTimeout,
    Duration? sendTimeout,
    bool allowRetry = true,
    int? maxRetries,
  }) async {
    try {
      queryParameters ??= {};
      header ??= {};
      var result = await _read(
        () => dio.head(
          url,
          queryParameters: queryParameters,
          options: Options(
            headers: header,
            receiveDataWhenStatusError: true,
            receiveTimeout: receiveTimeout,
            sendTimeout: sendTimeout,
          ),
          cancelToken: cancel,
        ),
        cancel,
        allowRetry: allowRetry,
        maxRetries: maxRetries,
      );
      return result;
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        return e.response!;
      } else {
        throw classifyNetworkError('HEAD', e);
      }
    }
  }
}
