import 'package:dio/dio.dart';

import 'core_log.dart';
import 'log_sanitizer.dart';

class CustomInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra["ts"] = DateTime.now().millisecondsSinceEpoch;
    final safeUri = redactUri(options.uri);
    if (CoreLog.requestLogType == RequestLogType.all) {
      final safeQuery = redactQueryParameters(options.queryParameters);
      final safeHeaders = redactHeaders(options.headers);
      CoreLog.i(
        '''[HTTP Request] [${options.method}]
Request URL：$safeUri
Request Query：$safeQuery
Request Data：${options.data}
Request Headers：$safeHeaders''',
      );
    } else if (CoreLog.requestLogType == RequestLogType.short) {
      CoreLog.i("[HTTP Request] [${options.method}] $safeUri");
    }

    super.onRequest(options, handler);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final startedAt = err.requestOptions.extra["ts"];
    final time = startedAt is int
        ? DateTime.now().millisecondsSinceEpoch - startedAt
        : -1;
    final safeUri = redactUri(err.requestOptions.uri);
    final safeMsg = sanitizeLogText(err.message ?? '');
    if (CoreLog.requestLogType == RequestLogType.all) {
      final safeQuery =
          redactQueryParameters(err.requestOptions.queryParameters);
      final safeReqHeaders = redactHeaders(err.requestOptions.headers);
      final safeRespHeaders = err.response == null
          ? null
          : redactHeaders(err.response!.headers.map);
      CoreLog.e('''[HTTP Error] [${err.type}] [Time:${time}ms]
$safeMsg

Request Method：${err.requestOptions.method}
Response Code：${err.response?.statusCode}
Request URL：$safeUri
Request Query：$safeQuery
Request Data：${err.requestOptions.data}
Request Headers：$safeReqHeaders
Response Headers：$safeRespHeaders
Response Data：${err.response?.data}''', err.stackTrace);
    } else {
      CoreLog.e(
        "[HTTP Error] [${err.type}] [Time:${time}ms]\n[${err.response?.statusCode}] $safeUri $safeMsg",
        err.stackTrace,
      );
    }

    super.onError(err, handler);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final startedAt = response.requestOptions.extra["ts"];
    final time = startedAt is int
        ? DateTime.now().millisecondsSinceEpoch - startedAt
        : -1;
    final safeUri = redactUri(response.requestOptions.uri);
    if (CoreLog.requestLogType == RequestLogType.all) {
      final safeQuery =
          redactQueryParameters(response.requestOptions.queryParameters);
      final safeReqHeaders = redactHeaders(response.requestOptions.headers);
      final safeRespHeaders = redactHeaders(response.headers.map);
      CoreLog.i(
        '''[HTTP Response] [time:${time}ms]
Request Method：${response.requestOptions.method}
Request Code：${response.statusCode}
Request URL：$safeUri
Request Query：$safeQuery
Request Data：${response.requestOptions.data}
Request Headers：$safeReqHeaders
Response Headers：$safeRespHeaders
Response Data：${response.data}''',
      );
    } else if (CoreLog.requestLogType == RequestLogType.short) {
      CoreLog.i(
        "[HTTP Response] [time:${time}ms] [${response.statusCode}] $safeUri",
      );
    }
    super.onResponse(response, handler);
  }
}
