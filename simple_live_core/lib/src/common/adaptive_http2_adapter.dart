import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brotli/brotli.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_http2_adapter/dio_http2_adapter.dart';
import 'package:http2/http2.dart';

const Set<String> kDefaultHttp2Hosts = {
  'live.douyin.com',
  'www.douyu.com',
  'api.live.bilibili.com',
  'api.bilibili.com',
};

const Set<String> _kForbiddenHttp2Headers = {
  'host',
  'authority',
  ':authority',
  ':method',
  ':path',
  ':scheme',
  'connection',
  'keep-alive',
  'transfer-encoding',
  'upgrade',
  'proxy-connection',
};

/// 调优后的 HTTP/1.1 连接池适配器（控制单主机并发与空闲保活时长，降低 CDN 半开连接复用失败概率）。
IOHttpClientAdapter createTunedIoAdapter({
  int maxConnectionsPerHost = 16,
  Duration idleTimeout = const Duration(seconds: 25),
  Duration connectionTimeout = const Duration(seconds: 8),
}) {
  return IOHttpClientAdapter(
    createHttpClient: () => HttpClient()
      ..maxConnectionsPerHost = maxConnectionsPerHost
      ..idleTimeout = idleTimeout
      ..connectionTimeout = connectionTimeout
      ..autoUncompress = true,
  );
}

Http2Adapter _createDefaultHttp2Adapter() => Http2Adapter(
      ConnectionManager(
        idleTimeout: const Duration(seconds: 25),
        handshakeTimeout: const Duration(seconds: 8),
        supportedProtocols: const ['h2', 'http/1.1'],
      ),
    );

/// 支持按主机路由 HTTP/2 多路复用，自动剥离 H1 非法请求头、解压响应体，并在协议/连接失败时透明降级回 HTTP/1.1。
class AdaptiveHttp2Adapter implements HttpClientAdapter {
  HttpClientAdapter _http1Adapter;
  HttpClientAdapter _http2Adapter;
  final bool _ownsHttp1;
  final bool _ownsHttp2;
  final Set<String> http2Hosts;
  final bool Function(Uri uri)? shouldUseHttp2;
  final Duration transientDowngradeTtl;
  final DateTime Function() _clock;
  final Set<String> _permanentDowngradedHosts = <String>{};
  final Map<String, DateTime> _transientDowngradedUntil = <String, DateTime>{};

  AdaptiveHttp2Adapter({
    HttpClientAdapter? http1Adapter,
    HttpClientAdapter? http2Adapter,
    this.http2Hosts = kDefaultHttp2Hosts,
    this.shouldUseHttp2,
    this.transientDowngradeTtl = const Duration(minutes: 3),
    DateTime Function()? clock,
  })  : _ownsHttp1 = http1Adapter == null,
        _ownsHttp2 = http2Adapter == null,
        _http1Adapter = http1Adapter ?? createTunedIoAdapter(),
        _http2Adapter = http2Adapter ?? _createDefaultHttp2Adapter(),
        _clock = clock ?? DateTime.now;

  HttpClientAdapter get http1Adapter => _http1Adapter;
  HttpClientAdapter get http2Adapter => _http2Adapter;

  void _pruneExpiredDowngrades() {
    if (_transientDowngradedUntil.isEmpty) return;
    final now = _clock();
    _transientDowngradedUntil.removeWhere((_, expiry) => !now.isBefore(expiry));
  }

  bool usesHttp2(Uri uri) =>
      uri.scheme == 'https' &&
      !isHostDowngraded(uri.host) &&
      http2Hosts.contains(uri.host) &&
      (shouldUseHttp2?.call(uri) ?? true);

  bool isHostDowngraded(String host) {
    if (_permanentDowngradedHosts.contains(host)) return true;
    _pruneExpiredDowngrades();
    return _transientDowngradedUntil.containsKey(host);
  }

  /// 克隆并清理仅适用于 HTTP/1.1 的请求头，同时补充 gzip 压缩声明以减小载荷。
  static RequestOptions sanitizeHttp2Options(RequestOptions options) {
    final cleaned = <String, dynamic>{};
    var hasAcceptEncoding = false;
    for (final entry in options.headers.entries) {
      final lower = entry.key.toLowerCase();
      if (_kForbiddenHttp2Headers.contains(lower)) continue;
      if (lower == 'accept-encoding') hasAcceptEncoding = true;
      cleaned[entry.key] = entry.value;
    }
    if (!hasAcceptEncoding) {
      cleaned['accept-encoding'] = 'gzip';
    }
    return options.copyWith(headers: cleaned);
  }

  /// 为不自带自动解压的 Http2Adapter 透明解码 gzip / deflate / br 响应流。
  static ResponseBody decodeCompressedBody(ResponseBody body) {
    final rawEncodings = <String>[];
    for (final entry in body.headers.entries) {
      if (entry.key.toLowerCase() == 'content-encoding') {
        rawEncodings.addAll(entry.value);
      }
    }
    final encoding = rawEncodings.join(',').toLowerCase().trim();
    if (encoding.isEmpty) return body;

    Stream<Uint8List>? decodedStream;
    if (encoding.contains('gzip')) {
      decodedStream = body.stream
          .cast<List<int>>()
          .transform(gzip.decoder)
          .map((chunk) =>
              chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
    } else if (encoding.contains('deflate')) {
      decodedStream = body.stream
          .cast<List<int>>()
          .transform(zlib.decoder)
          .map((chunk) =>
              chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
    } else if (encoding.contains('br')) {
      decodedStream = _decodeBrotliStream(body.stream);
    }
    if (decodedStream == null) return body;

    final nextHeaders = <String, List<String>>{};
    for (final entry in body.headers.entries) {
      final lower = entry.key.toLowerCase();
      if (lower == 'content-encoding' || lower == 'content-length') continue;
      nextHeaders[entry.key] = List<String>.from(entry.value);
    }

    return ResponseBody(
      decodedStream,
      body.statusCode,
      headers: nextHeaders,
      statusMessage: body.statusMessage,
      isRedirect: body.isRedirect,
      redirects: body.redirects,
    )..extra.addAll(body.extra);
  }

  static Stream<Uint8List> _decodeBrotliStream(Stream<Uint8List> source) async* {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in source) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (bytes.isEmpty) return;
    final decoded = brotli.decode(bytes);
    yield decoded is Uint8List ? decoded : Uint8List.fromList(decoded);
  }

  bool _isPermanentH2Failure(Object error) {
    if (error is DioH2NotSupportedException) return true;
    if (error is DioException) {
      if (error.error is DioH2NotSupportedException) return true;
      return error.type == DioExceptionType.badCertificate;
    }
    return false;
  }

  bool _shouldDowngradeHost(Object error) {
    if (error is DioH2NotSupportedException ||
        error is TimeoutException ||
        error is HandshakeException ||
        error is TlsException ||
        error is TransportException ||
        error is SocketException ||
        error is HttpException) {
      return true;
    }
    if (error is DioException) {
      return error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.badCertificate ||
          error.type == DioExceptionType.unknown;
    }
    return false;
  }

  void _resetHttp2AdapterIfOwned() {
    if (!_ownsHttp2) return;
    final oldH2 = _http2Adapter;
    _http2Adapter = _createDefaultHttp2Adapter();
    oldH2.close(force: true);
  }

  void _recordDowngrade(String host, Object error) {
    if (!_shouldDowngradeHost(error)) return;
    if (_isPermanentH2Failure(error)) {
      _permanentDowngradedHosts.add(host);
      _transientDowngradedUntil.remove(host);
      return;
    }
    if (!_permanentDowngradedHosts.contains(host) &&
        transientDowngradeTtl > Duration.zero) {
      _transientDowngradedUntil[host] = _clock().add(transientDowngradeTtl);
    }
  }

  /// 重置底层 HTTP/1.1 与 HTTP/2 连接池，并清理临时连接降级标记（网络重连或切换后调用）。
  void resetConnections() {
    _transientDowngradedUntil.clear();
    final oldH1 = _http1Adapter;
    final oldH2 = _http2Adapter;
    if (_ownsHttp1) {
      _http1Adapter = createTunedIoAdapter();
    }
    if (_ownsHttp2) {
      _http2Adapter = _createDefaultHttp2Adapter();
    }
    oldH1.close(force: true);
    oldH2.close(force: true);
  }

  Future<ResponseBody> _fetchHttp2WithCancel(
    RequestOptions options,
    RequestOptions h2Options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final fetchFuture = _http2Adapter.fetch(
      h2Options,
      requestStream,
      cancelFuture,
    );
    if (cancelFuture == null) return fetchFuture;

    final completer = Completer<ResponseBody>();
    fetchFuture.then(
      (body) {
        if (!completer.isCompleted) {
          completer.complete(body);
        } else {
          unawaited(body.stream.listen((_) {}, onError: (_) {}).cancel());
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    cancelFuture.then<void>(
      (_) {
        if (!completer.isCompleted) {
          completer.completeError(
            DioException.requestCancelled(
              requestOptions: options,
              reason: 'cancelled',
            ),
          );
        }
      },
      onError: (_) {
        if (!completer.isCompleted) {
          completer.completeError(
            DioException.requestCancelled(
              requestOptions: options,
              reason: 'cancelled',
            ),
          );
        }
      },
    );
    return completer.future;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    if (!usesHttp2(uri)) {
      return _http1Adapter.fetch(options, requestStream, cancelFuture);
    }

    final h2Options = sanitizeHttp2Options(options);
    try {
      final response = await _fetchHttp2WithCancel(
        options,
        h2Options,
        requestStream,
        cancelFuture,
      );
      return decodeCompressedBody(response);
    } catch (error) {
      if (error is DioException &&
          (error.type == DioExceptionType.badResponse ||
              error.type == DioExceptionType.cancel)) {
        rethrow;
      }
      _recordDowngrade(uri.host, error);
      _resetHttp2AdapterIfOwned();
      if (requestStream != null) {
        rethrow;
      }
      return _http1Adapter.fetch(options, null, cancelFuture);
    }
  }

  @override
  void close({bool force = false}) {
    _http1Adapter.close(force: force);
    _http2Adapter.close(force: force);
  }
}
