import 'package:dio/dio.dart';

import 'common/core_error.dart';

/// 快手扫码登录状态
enum KuaishouQrStatus {
  /// 等待扫码 / 等待确认（长轮询中）
  waiting,

  /// 已扫码，等待手机端确认
  scanned,

  /// 登录成功，携带换取到的 Cookie
  success,

  /// 二维码已过期，需要重新生成
  expired,

  /// 未知错误
  error,
}

/// 扫码轮询单次返回
class KuaishouQrPollResult {
  const KuaishouQrPollResult(
    this.status, {
    this.message = '',
    this.cookie = '',
    this.qrToken = '',
  });

  final KuaishouQrStatus status;
  final String message;

  /// 登录成功时携带的完整 Cookie 串
  final String cookie;

  /// 确认成功时下发的 qrToken，用于换取登录态
  final String qrToken;

  bool get isTerminal =>
      status == KuaishouQrStatus.success ||
      status == KuaishouQrStatus.expired ||
      status == KuaishouQrStatus.error;
}

/// 快手二维码登录（passport）。
///
/// 接口语义已实测/抓包确认（id.kuaishou.com）：
/// - qr/start：POST form sid，返回 imageData(base64 PNG)/qrLoginToken/qrLoginSignature/expireTime
/// - qr/scanResult：长轮询（约 60s）；期间无人扫码返回 result=707"登录二维码已过期"，
///   扫码后立即返回账号信息（待手机确认）
/// - qr/acceptResult：长轮询；手机端点击确认后返回 qrToken
/// - pass/kuaishou/login/qr/callback：提交 qrToken，响应 Set-Cookie 下发登录态
class KuaishouPassport {
  KuaishouPassport();

  /// 使用直播 Web 端会话域，换取的 Cookie 可直接用于 live.kuaishou.com
  static const sid = "kuaishou.live.web";

  static const _host = "https://id.kuaishou.com";

  /// 长轮询接口服务器会挂住约 60s，超时需放宽
  static const _longPollTimeout = Duration(seconds: 75);
  static const _shortTimeout = Duration(seconds: 15);

  static const _userAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36 Edg/125.0.0.0";

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: _shortTimeout,
      sendTimeout: _shortTimeout,
      headers: {"user-agent": _userAgent, "referer": "https://live.kuaishou.com/"},
    ),
  );

  /// 生成登录二维码
  Future<Map<String, dynamic>> startQr() async {
    final data = await _postForm(
      "$_host/rest/c/infra/ks/qr/start",
      {"sid": sid},
      _shortTimeout,
    );
    if (data is! Map || data["result"] != 1) {
      throw CoreError(_errMsg(data, "生成快手登录二维码失败"));
    }
    return Map<String, dynamic>.from(data);
  }

  /// 长轮询扫码状态：waiting=无人扫码挂起中，scanned=已扫码待确认，
  /// expired=二维码过期（可直接 startQr 重开），error=其他错误
  Future<KuaishouQrPollResult> pollScanResult(
    String qrLoginToken,
    String qrLoginSignature,
  ) async {
    final data = await _postForm(
      "$_host/rest/c/infra/ks/qr/scanResult",
      {
        "qrLoginToken": qrLoginToken,
        "qrLoginSignature": qrLoginSignature,
        "sid": sid,
      },
      _longPollTimeout,
    );
    // 实测：无人扫码时请求挂住约 60s 后返回 result=707；
    // 扫码后立即返回 result=1 及账号信息（待手机端确认）
    final parsed = _parsePollResult(data);
    if (parsed.status == KuaishouQrStatus.waiting) {
      return KuaishouQrPollResult(
        KuaishouQrStatus.scanned,
        message: parsed.message,
      );
    }
    return parsed;
  }

  /// 长轮询确认结果：手机端确认后返回 qrToken
  Future<KuaishouQrPollResult> waitAcceptResult(
    String qrLoginToken,
    String qrLoginSignature,
  ) async {
    final data = await _postForm(
      "$_host/rest/c/infra/ks/qr/acceptResult",
      {
        "qrLoginToken": qrLoginToken,
        "qrLoginSignature": qrLoginSignature,
        "sid": sid,
      },
      _longPollTimeout,
    );
    final parsed = _parsePollResult(data);
    if (parsed.status == KuaishouQrStatus.waiting) {
      final qrToken = data is Map ? data["qrToken"]?.toString() ?? "" : "";
      return KuaishouQrPollResult(
        KuaishouQrStatus.success,
        message: parsed.message,
        qrToken: qrToken,
      );
    }
    return parsed;
  }

  /// 用 qrToken 换取登录态，返回可直接注入的 Cookie 串
  Future<String> exchangeCallback(String qrToken) async {
    late Response response;
    try {
      response = await _dio.post(
        "$_host/pass/kuaishou/login/qr/callback",
        data: {"qrToken": qrToken, "sid": sid},
        options: Options(
          responseType: ResponseType.json,
          contentType: Headers.formUrlEncodedContentType,
          receiveTimeout: _shortTimeout,
        ),
      );
    } on DioException catch (e) {
      throw CoreError("快手登录回调请求失败：${e.message}");
    }
    if (response.statusCode != 200) {
      throw CoreError("快手登录回调请求失败：HTTP ${response.statusCode}");
    }
    final cookie = _collectSetCookies(response);
    if (cookie.isEmpty) {
      throw CoreError("快手登录回调未返回登录态 Cookie");
    }
    return cookie;
  }

  // ---- 内部实现 ----

  /// 关闭底层客户端并取消进行中的长轮询请求（页面退出时调用）
  void dispose() {
    _dio.close(force: true);
  }

  KuaishouQrPollResult _parsePollResult(dynamic data) {
    if (data is! Map) {
      return KuaishouQrPollResult(
        KuaishouQrStatus.error,
        message: "快手扫码接口返回异常",
      );
    }
    final result = data["result"];
    final msg = data["error_msg"]?.toString() ?? "";
    if (result == 1) {
      return KuaishouQrPollResult(KuaishouQrStatus.waiting, message: msg);
    }
    if (result == 707) {
      return KuaishouQrPollResult(KuaishouQrStatus.expired, message: msg);
    }
    return KuaishouQrPollResult(
      KuaishouQrStatus.error,
      message: msg.isEmpty ? "快手扫码接口返回 result=$result" : msg,
    );
  }

  Future<dynamic> _postForm(
    String url,
    Map<String, String> fields,
    Duration timeout,
  ) async {
    try {
      final response = await _dio.post(
        url,
        data: fields,
        options: Options(
          responseType: ResponseType.json,
          contentType: Headers.formUrlEncodedContentType,
          sendTimeout: _shortTimeout,
          receiveTimeout: timeout,
        ),
      );
      return response.data;
    } on DioException catch (e) {
      // 长轮询被取消时向上抛出，其余归一为 CoreError
      if (e.type == DioExceptionType.cancel) {
        rethrow;
      }
      throw CoreError("请求快手登录接口失败：${e.message}");
    }
  }

  String _errMsg(dynamic data, String fallback) {
    if (data is Map) {
      final msg = data["error_msg"]?.toString() ?? "";
      if (msg.isNotEmpty) {
        return msg;
      }
    }
    return fallback;
  }

  /// 汇总响应 Set-Cookie 为 "k=v; k2=v2" 串
  String _collectSetCookies(Response response) {
    final values = <String, String>{};
    final raw = response.headers["set-cookie"];
    for (final line in raw ?? const <String>[]) {
      final first = line.split(";").first;
      final idx = first.indexOf("=");
      if (idx <= 0) {
        continue;
      }
      final name = first.substring(0, idx).trim();
      final value = first.substring(idx + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) {
        values.putIfAbsent(name, () => value);
      }
    }
    return values.entries.map((e) => "${e.key}=${e.value}").join("; ");
  }
}
