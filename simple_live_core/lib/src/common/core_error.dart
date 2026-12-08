enum CoreErrorKind {
  unknown,
  connection,
  timeout,
  rateLimit,
  serverError,
  auth,
  invalidEndpoint,
  parse,
  cancelled,
  nativeLibrary,
}

class CoreError extends Error {
  /// 错误码
  final int statusCode;

  /// 错误信息
  final String message;

  /// 结构化异常分类
  final CoreErrorKind kind;

  /// 服务端或上游要求的退避等待时间（如 Retry-After）
  final Duration? retryAfter;

  /// 原始底层异常对象
  final Object? cause;

  CoreError(
    this.message, {
    this.statusCode = 0,
    CoreErrorKind? kind,
    this.retryAfter,
    this.cause,
  }) : kind = kind ?? inferKind(statusCode: statusCode, message: message);

  bool get isRetryable =>
      kind == CoreErrorKind.connection ||
      kind == CoreErrorKind.timeout ||
      kind == CoreErrorKind.rateLimit ||
      kind == CoreErrorKind.serverError;

  static CoreErrorKind inferKind({
    int statusCode = 0,
    String message = '',
  }) {
    final lower = message.toLowerCase();
    if (lower.contains('js_newruntime') ||
        lower.contains('quickjs_bindings') ||
        lower.contains('dynamiclibrary') ||
        lower.contains('no available native assets')) {
      return CoreErrorKind.nativeLibrary;
    }
    if (lower.contains('cancel') || lower.contains('已取消')) {
      return CoreErrorKind.cancelled;
    }
    if (statusCode == 401) {
      return CoreErrorKind.auth;
    }
    if (statusCode == 403) {
      if (lower.contains('风控') ||
          lower.contains('限流') ||
          lower.contains('验证码') ||
          lower.contains('captcha') ||
          lower.contains('verify') ||
          lower.contains('rate limit')) {
        return CoreErrorKind.rateLimit;
      }
      return CoreErrorKind.auth;
    }
    if (statusCode == 400 || statusCode == 404 || statusCode == 410) {
      return CoreErrorKind.invalidEndpoint;
    }
    if (statusCode == 412 || statusCode == 429 || statusCode == 444) {
      return CoreErrorKind.rateLimit;
    }
    if (statusCode >= 500 && statusCode < 600) {
      return CoreErrorKind.serverError;
    }
    if (lower.contains('timeout') ||
        lower.contains('timed out') ||
        lower.contains('超时')) {
      return CoreErrorKind.timeout;
    }
    if (lower.contains('444') ||
        lower.contains('429') ||
        lower.contains('风控') ||
        lower.contains('验证码') ||
        lower.contains('captcha') ||
        lower.contains('verify') ||
        lower.contains('rate limit') ||
        lower.contains('too many') ||
        lower.contains('限流') ||
        lower.contains('频繁')) {
      return CoreErrorKind.rateLimit;
    }
    if (lower.contains('socket') ||
        lower.contains('handshake') ||
        lower.contains('connection') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('网络连接') ||
        lower.contains('请求失败')) {
      return CoreErrorKind.connection;
    }
    return CoreErrorKind.unknown;
  }

  @override
  String toString() {
    if (statusCode != 0) {
      return statusCodeToString(statusCode);
    }

    return message;
  }

  String statusCodeToString(int statusCode) {
    switch (statusCode) {
      case 400:
        return "错误的请求(400)";
      case 401:
        return "无权限访问资源(401)";
      case 403:
        return "无权限访问资源(403)";
      case 404:
        return "服务器找不到请求的资源(404)";
      case 412:
        return "平台接口限流(412)";
      case 429:
        return "请求过于频繁(429)";
      case 444:
        return "平台风控拦截(444)";
      case 500:
        return "服务器出现错误(500)";
      case 502:
        return "服务器出现错误(502)";
      case 503:
        return "服务器出现错误(503)";
      case 504:
        return "服务器网关超时(504)";
      default:
        return "连接服务器失败，请稍后再试($statusCode)";
    }
  }
}
