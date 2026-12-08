import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 将任意技术异常归类为统一的结构化异常类型。
CoreErrorKind classifyErrorKind(Object error) {
  if (error is CoreError) {
    if (error.kind != CoreErrorKind.unknown) {
      return error.kind;
    }
    return CoreError.inferKind(
      statusCode: error.statusCode,
      message: error.message,
    );
  }
  if (isNativeAssetLoadError(error)) {
    return CoreErrorKind.nativeLibrary;
  }
  if (error is TimeoutException) {
    return CoreErrorKind.timeout;
  }
  if (error is FormatException) {
    return CoreErrorKind.parse;
  }
  if (error is SocketException ||
      error is HandshakeException ||
      error is HttpException ||
      error is TlsException) {
    return CoreErrorKind.connection;
  }
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.cancel:
        return CoreErrorKind.cancelled;
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return CoreErrorKind.timeout;
      case DioExceptionType.connectionError:
      case DioExceptionType.badCertificate:
        return CoreErrorKind.connection;
      case DioExceptionType.badResponse:
        return CoreError.inferKind(
          statusCode: error.response?.statusCode ?? 0,
          message: error.message ?? '',
        );
      case DioExceptionType.unknown:
        final inner = error.error;
        if (inner != null) {
          return classifyErrorKind(inner);
        }
        return CoreErrorKind.unknown;
    }
  }
  final text = error.toString().toLowerCase();
  if (text.contains('dynamiclibrary') ||
      text.contains('js_newruntime') ||
      text.contains('quickjs_bindings') ||
      text.contains('no available native assets')) {
    return CoreErrorKind.nativeLibrary;
  }
  if (text.contains('timeoutexception') ||
      text.contains('timed out') ||
      text.contains('请求超时') ||
      text.contains('连接超时')) {
    return CoreErrorKind.timeout;
  }
  if (text.contains('444') ||
      text.contains('429') ||
      text.contains('风控') ||
      text.contains('验证码') ||
      text.contains('verify') ||
      text.contains('captcha') ||
      text.contains('rate limit') ||
      text.contains('too many') ||
      text.contains('频繁') ||
      text.contains('限流')) {
    return CoreErrorKind.rateLimit;
  }
  if (text.contains('socketexception') ||
      text.contains('handshakeexception') ||
      text.contains('failed host lookup') ||
      text.contains('connection refused') ||
      text.contains('connection reset') ||
      text.contains('connection closed') ||
      text.contains('connection terminated') ||
      text.contains('network is unreachable') ||
      text.contains('网络连接')) {
    return CoreErrorKind.connection;
  }
  return CoreErrorKind.unknown;
}

/// 仅对临时连接异常、超时、服务端错误及平台限流执行自动补偿重试；鉴权失效、接口失效、解析异常、取消与原生库异常不重试。
bool isRetryableError(Object error) {
  final kind = classifyErrorKind(error);
  return kind == CoreErrorKind.connection ||
      kind == CoreErrorKind.timeout ||
      kind == CoreErrorKind.rateLimit ||
      kind == CoreErrorKind.serverError;
}

/// 若异常附带明确的服务端重试等待建议（如 Retry-After），返回该时长。
Duration? extractRetryAfter(Object error) =>
    error is CoreError ? error.retryAfter : null;

/// 原生运行库 / QuickJS Native Assets 加载失败。
bool isNativeLibraryError(Object error) =>
    classifyErrorKind(error) == CoreErrorKind.nativeLibrary;

/// 请求或连接超时异常。
bool isTimeoutError(Object error) =>
    classifyErrorKind(error) == CoreErrorKind.timeout;

/// 鉴权失败或登录凭证失效。
bool isAuthError(Object error) =>
    classifyErrorKind(error) == CoreErrorKind.auth;

/// 接口路径或房间号失效（如 404/410）。
bool isInvalidEndpointError(Object error) =>
    classifyErrorKind(error) == CoreErrorKind.invalidEndpoint;

/// 响应结构解析失败。
bool isParseError(Object error) =>
    classifyErrorKind(error) == CoreErrorKind.parse;

/// 网络连接、DNS、证书、服务端 5xx 或超时异常。
bool isNetworkError(Object error) {
  final kind = classifyErrorKind(error);
  return kind == CoreErrorKind.connection ||
      kind == CoreErrorKind.timeout ||
      kind == CoreErrorKind.serverError;
}

/// 平台接口限流、风控或触发校验。
bool isRateLimitError(Object error) =>
    classifyErrorKind(error) == CoreErrorKind.rateLimit;

/// 将技术异常转换为简洁易懂的中文提示，避免直接暴露英文堆栈或 FFI 报错。
String formatUserFriendlyError(Object error) {
  switch (classifyErrorKind(error)) {
    case CoreErrorKind.nativeLibrary:
      return '内置签名组件加载失败，请重新安装或重启应用';
    case CoreErrorKind.timeout:
      return '请求超时，请检查网络连接后重试';
    case CoreErrorKind.rateLimit:
      return '平台接口限流或触发校验，请稍后重试';
    case CoreErrorKind.auth:
      return '平台登录状态失效或无权限，请重新登录';
    case CoreErrorKind.connection:
      return '网络连接异常，请检查网络后重试';
    case CoreErrorKind.serverError:
      return '平台服务暂时异常，请稍后重试';
    case CoreErrorKind.invalidEndpoint:
      return '房间不存在或平台接口已调整';
    case CoreErrorKind.parse:
      return '平台返回数据解析异常，请稍后重试';
    case CoreErrorKind.cancelled:
      return '已取消当前操作';
    case CoreErrorKind.unknown:
      break;
  }

  var text = sanitizeLogText(error.toString()).trim();
  for (final prefix in const [
    'Exception:',
    'Bad state:',
    'Invalid argument(s):',
    'CoreError:',
    'FormatException:',
  ]) {
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
    }
  }
  text = text.replaceAll('Exception:', '').trim();

  final hasChinese = RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
  final looksLikeStack = text.contains('#0 ') ||
      text.contains('package:') ||
      text.toLowerCase().contains('stacktrace');
  if (hasChinese && !looksLikeStack) {
    final firstLine = text.split(RegExp(r'[\r\n]+')).first.trim();
    if (firstLine.isNotEmpty) {
      return firstLine.length > 80
          ? '${firstLine.substring(0, 80)}…'
          : firstLine;
    }
  }
  return '数据加载失败，请稍后重试';
}
