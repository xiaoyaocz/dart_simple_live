import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart' as core;
import 'package:test/test.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  Future<ResponseBody> Function(RequestOptions options, int attempt)? handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final attempt = requests.length;
    if (handler != null) {
      return handler!(options, attempt);
    }
    return ResponseBody.fromString('{"ok":true}', 200, headers: {
      'content-type': ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CoreError 结构化分类与 HTTP 状态码推断', () {
    test('区分连接、超时、限流、鉴权、接口失效、解析与原生库异常', () {
      expect(CoreError('无权限', statusCode: 401).kind, CoreErrorKind.auth);
      expect(CoreError('无权限', statusCode: 403).kind, CoreErrorKind.auth);
      expect(CoreError('触发风控拦截', statusCode: 403).kind, CoreErrorKind.rateLimit);
      expect(CoreError('not found', statusCode: 404).kind,
          CoreErrorKind.invalidEndpoint);
      expect(CoreError('gone', statusCode: 410).kind,
          CoreErrorKind.invalidEndpoint);
      expect(CoreError('rate limit', statusCode: 429).kind,
          CoreErrorKind.rateLimit);
      expect(CoreError('blocked', statusCode: 444).kind, CoreErrorKind.rateLimit);
      expect(CoreError('bad gateway', statusCode: 502).kind,
          CoreErrorKind.serverError);
      expect(CoreError('JS_NewRuntime missing').kind,
          CoreErrorKind.nativeLibrary);

      expect(CoreError('conn', kind: CoreErrorKind.connection).isRetryable,
          isTrue);
      expect(
          CoreError('timeout', kind: CoreErrorKind.timeout).isRetryable, isTrue);
      expect(CoreError('429', statusCode: 429).isRetryable, isTrue);
      expect(CoreError('503', statusCode: 503).isRetryable, isTrue);
      expect(CoreError('auth', statusCode: 401).isRetryable, isFalse);
      expect(CoreError('404', statusCode: 404).isRetryable, isFalse);
      expect(CoreError('bad json', kind: CoreErrorKind.parse).isRetryable,
          isFalse);
      expect(
          CoreError('JS_NewRuntime', kind: CoreErrorKind.nativeLibrary)
              .isRetryable,
          isFalse);
    });
  });

  group('HttpClient 重试、退避、Retry-After 与错误分类', () {
    test('底层连接断开/超时/503/429 自动重试恢复并遵守 Retry-After', () async {
      final client = core.HttpClient()
        ..retryBaseDelay = const Duration(milliseconds: 5);
      final adapter = _ScriptedAdapter();
      client.dio.httpClientAdapter = adapter;

      // 1. 复用空闲断连的 HttpException (DioExceptionType.unknown + inner HttpException)
      adapter.handler = (options, attempt) async {
        if (attempt == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.unknown,
            error: const HttpException('Connection closed before full header'),
          );
        }
        return ResponseBody.fromString('{"ok":"h1"}', 200, headers: {
          'content-type': ['application/json'],
        });
      };
      expect(await client.getJson('https://example.invalid/keepalive'),
          {'ok': 'h1'});
      expect(adapter.requests.length, 2);

      // 2. receiveTimeout 可恢复
      adapter.requests.clear();
      adapter.handler = (options, attempt) async {
        if (attempt == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return ResponseBody.fromString('ok-timeout', 200);
      };
      expect(
          await client.getText('https://example.invalid/timeout'), 'ok-timeout');
      expect(adapter.requests.length, 2);

      // 3. HTTP 429 遵循 Retry-After 等待后重试恢复
      adapter.requests.clear();
      final timestamps = <DateTime>[];
      adapter.handler = (options, attempt) async {
        timestamps.add(DateTime.now());
        if (attempt == 1) {
          throw DioException.badResponse(
            statusCode: 429,
            requestOptions: options,
            response: Response(
              requestOptions: options,
              statusCode: 429,
              headers: Headers.fromMap({
                'retry-after': ['1'],
              }),
            ),
          );
        }
        return ResponseBody.fromString('{"ok":429}', 200, headers: {
          'content-type': ['application/json'],
        });
      };
      client.maxRetryAfterWait = const Duration(milliseconds: 80);
      final json429 = await client.getJson('https://example.invalid/429');
      expect(json429, {'ok': 429});
      expect(adapter.requests.length, 2);
      expect(
        timestamps[1].difference(timestamps[0]),
        greaterThanOrEqualTo(const Duration(milliseconds: 60)),
      );
    });

    test('永久性错误(401/404/444/bare unknown)与POST不盲目重试，取消信号立即中断退避', () async {
      final client = core.HttpClient()
        ..retryBaseDelay = const Duration(milliseconds: 5);
      final adapter = _ScriptedAdapter();
      client.dio.httpClientAdapter = adapter;

      for (final statusCode in [401, 403, 404, 444]) {
        adapter.requests.clear();
        adapter.handler = (options, _) async => throw DioException.badResponse(
              statusCode: statusCode,
              requestOptions: options,
              response: Response(requestOptions: options, statusCode: statusCode),
            );
        await expectLater(
          client.getJson('https://example.invalid/$statusCode'),
          throwsA(isA<CoreError>()
              .having((e) => e.statusCode, 'statusCode', statusCode)),
        );
        expect(adapter.requests.length, 1);
      }

      // bare unknown (error == null) 不触发底层重试，保持上层回退节奏
      adapter.requests.clear();
      adapter.handler = (options, _) async =>
          throw DioException(requestOptions: options);
      await expectLater(
        client.getText('https://example.invalid/bare-unknown'),
        throwsA(isA<CoreError>()),
      );
      expect(adapter.requests.length, 1);

      // 429 即使 Retry-After 很长，CancelToken 也会立即打断等待
      adapter.requests.clear();
      client.retryBaseDelay = const Duration(seconds: 2);
      adapter.handler = (options, _) async => throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
          );
      final cancel = CancelToken();
      final future = expectLater(
        client.getText('https://example.invalid/cancel-wait', cancel: cancel),
        throwsA(isA<CoreError>()
            .having((e) => e.kind, 'kind', CoreErrorKind.cancelled)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      cancel.cancel();
      await future;
      expect(adapter.requests.length, 1);
    });
  });

  group('日志敏感信息脱敏 (LogSanitizer)', () {
    test('彻底遮罩 Cookie、Authorization、SESSDATA、ttwid、token 与 a_bogus', () {
      final headers = redactHeaders({
        'Cookie': 'SESSDATA=secret_sess; bili_jct=secret_jct',
        'Authorization': 'Bearer super_secret_token',
        'User-Agent': 'Chrome/125.0',
      });
      expect(headers['Cookie'], kRedactedPlaceholder);
      expect(headers['Authorization'], kRedactedPlaceholder);
      expect(headers['User-Agent'], 'Chrome/125.0');

      final safeUri = redactUri(
        Uri.parse(
          'https://live.douyin.com/webcast/room/web/enter/?web_rid=123&a_bogus=XYZ&msToken=ABC',
        ),
      );
      expect(safeUri, contains('web_rid=123'));
      expect(safeUri, isNot(contains('XYZ')));
      expect(safeUri, isNot(contains('ABC')));

      final safeText = sanitizeLogText(
        'Cookie: ttwid=secret123; SESSDATA=secret456; token=tok789 虎牙连接超时',
      );
      expect(safeText, isNot(contains('secret123')));
      expect(safeText, isNot(contains('secret456')));
      expect(safeText, isNot(contains('tok789')));
      expect(safeText, contains('虎牙连接超时'));
    });
  });

  group('各平台边缘响应与错误语义', () {
    late Dio original;
    setUp(() {
      CoreLog.enableLog = false;
      original = core.HttpClient.instance.dio;
    });
    tearDown(() {
      core.HttpClient.instance.dio.close(force: true);
      core.HttpClient.instance.dio = original;
    });

    test('B站批量接口命中 -412 限流或 -101 鉴权或全片网络失败时抛结构化 CoreError', () async {
      final dio = Dio();
      var mode = 'rateLimit';
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (mode == 'rateLimit') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': -412, 'message': 'request blocked'},
          ));
          return;
        }
        if (mode == 'auth') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': -101, 'message': 'not login'},
          ));
          return;
        }
        handler.reject(DioException(
          requestOptions: options,
          type: DioExceptionType.connectionTimeout,
        ));
      }));
      core.HttpClient.instance.dio = dio;

      final site = BiliBiliSite()..buvid3 = 'test';
      await expectLater(
        site.getFollowStatusBatch(roomIds: ['1', '2']),
        throwsA(
          isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.rateLimit),
        ),
      );

      mode = 'auth';
      await expectLater(
        site.getFollowStatusBatch(roomIds: ['1', '2']),
        throwsA(
          isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.auth),
        ),
      );

      mode = 'timeout';
      await expectLater(
        site.getFollowStatusBatch(roomIds: ['1', '2']),
        throwsA(
          isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.timeout),
        ),
      );
    });

    test('虎牙 profileRoom=0 置空且 HTML 缺少 HNF_GLOBAL_INIT 时返回可控解析异常', () async {
      final dio = Dio();
      var mode = 'zeroProfile';
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (options.uri.host == 'mp.huya.com') {
          if (mode == 'zeroProfile') {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data': {
                  'liveStatus': 'OFF',
                  'liveData': {'profileRoom': 0},
                },
              },
            ));
            return;
          }
          handler.reject(DioException(requestOptions: options));
          return;
        }
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: '<html>invalid page without global init</html>',
        ));
      }));
      core.HttpClient.instance.dio = dio;

      final site = HuyaSite();
      final zeroStatus = await site.getFollowStatus(roomId: '991111');
      expect(zeroStatus.isLive, isFalse);
      expect(zeroStatus.resolvedRoomId, isNull);

      mode = 'fallbackMissingScript';
      await expectLater(
        site.getFollowStatus(roomId: '991111'),
        throwsA(
          isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.parse),
        ),
      );
    });

    test('斗鱼无法解析房间号时返回 invalidEndpoint 避免无效补偿重试', () async {
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (options.uri.path == '/betard/71017') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: '<!DOCTYPE html><html>not found</html>',
          ));
          return;
        }
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: '<html>no pageProps</html>',
        ));
      }));
      core.HttpClient.instance.dio = dio;

      await expectLater(
        DouyuSite().getFollowStatus(roomId: '71017'),
        throwsA(isA<CoreError>()
            .having((e) => e.kind, 'kind', CoreErrorKind.invalidEndpoint)),
      );
    });
  });
}
