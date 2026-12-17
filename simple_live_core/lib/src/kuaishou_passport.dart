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
  ///
  /// 完整链路（浏览器抓包逆向确认）：
  /// 1. qr/callback 换 passToken/did/userId 等 Cookie
  /// 2. GET live.kuaishou.com 首页补齐 bfb1s/clientid/client_key/kpn
  /// 3. POST id.kuaishou.com/pass/kuaishou/login/passToken（body sid，passToken 走 Cookie）
  ///    换 authToken
  /// 4. POST live.kuaishou.com/rest/infra/sts?authToken=..&sid=..
  ///    下发 kuaishou.live.web_st/web_ph（弹幕与直播间接口的凭证）
  Future<String> exchangeCallback(String qrToken) async {
    final jar = <String, String>{};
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
    final callbackData = response.data;
    if (callbackData is Map &&
        callbackData["result"] != null &&
        callbackData["result"] != 1) {
      throw CoreError(_errMsg(callbackData, "快手登录确认失败，请重新扫码"));
    }
    _mergeSetCookies(jar, response);
    // 少数情况下 passToken 不在 Set-Cookie 而在响应体里
    if (!jar.containsKey("passToken") && callbackData is Map) {
      final token = callbackData["passToken"]?.toString() ?? "";
      if (token.isNotEmpty) {
        jar["passToken"] = token;
      }
    }
    if (!jar.containsKey("passToken")) {
      throw CoreError("快手登录回调未返回登录态 Cookie，请重新扫码");
    }

    // 访问直播首页，补齐 live 域基础 Cookie
    try {
      final homepage = await _dio.get(
        "https://live.kuaishou.com/",
        options: Options(responseType: ResponseType.plain, receiveTimeout: _shortTimeout),
      );
      _mergeSetCookies(jar, homepage);
    } on DioException catch (e) {
      throw CoreError("访问快手直播首页失败：${e.message}");
    }

    // passToken 兑换 authToken
    final tokenInfo = await _exchangeAuthToken(jar);

    // authToken 换取 live web_st
    await _exchangeSts(jar, tokenInfo["authToken"]!, tokenInfo["stsUrl"] ?? "");
    return jar.entries.map((e) => "${e.key}=${e.value}").join("; ");
  }

  /// POST id.kuaishou.com/pass/kuaishou/login/passToken 获取 authToken
  ///
  /// 响应是 passport SDK 的原始格式，字段名带 sid 前缀，例如
  /// `kuaishou.live.web.at`（SDK 内部再映射成 authToken），同时附带
  /// stsUrl 指向下发 web_st 的接口。
  Future<Map<String, String>> _exchangeAuthToken(
    Map<String, String> jar,
  ) async {
    final cookieHeader = _jarCookieHeader(jar, [
      "did",
      "passToken",
      "userId",
      "kpn",
    ]);
    late Response response;
    try {
      response = await _dio.post(
        "$_host/pass/kuaishou/login/passToken",
        data: {"sid": sid},
        options: Options(
          responseType: ResponseType.json,
          headers: {"cookie": cookieHeader},
          receiveTimeout: _shortTimeout,
        ),
      );
    } on DioException catch (e) {
      throw CoreError("快手登录态换 authToken 失败：${e.message}");
    }
    _mergeSetCookies(jar, response);
    final data = response.data;
    if (data is! Map || data["result"] != 1) {
      throw CoreError(_errMsg(data, "快手登录态校验失败，请重新扫码"));
    }
    var authToken = data["authToken"]?.toString() ?? "";
    if (authToken.isEmpty) {
      authToken = data["$sid.at"]?.toString() ?? "";
    }
    if (authToken.isEmpty) {
      // 兼容不同 sid 前缀或字段改名
      for (final entry in data.entries) {
        if (entry.key.toString().endsWith(".at") &&
            entry.value != null &&
            entry.value.toString().isNotEmpty) {
          authToken = entry.value.toString();
          break;
        }
      }
    }
    if (authToken.isEmpty) {
      throw CoreError("快手登录态未返回 authToken，请重新扫码");
    }
    return {
      "authToken": authToken,
      "stsUrl": data["stsUrl"]?.toString() ?? "",
    };
  }

  /// POST live.kuaishou.com/rest/infra/sts 下发 web_st/web_ph
  Future<void> _exchangeSts(
    Map<String, String> jar,
    String authToken,
    String stsUrl,
  ) async {
    final url = stsUrl.isNotEmpty
        ? stsUrl
        : "https://live.kuaishou.com/rest/infra/sts";
    late Response response;
    try {
      response = await _dio.post(
        url,
        queryParameters: {"authToken": authToken, "sid": sid},
        options: Options(
          responseType: ResponseType.json,
          headers: {
            "cookie": _jarCookieHeader(jar, [
              "did",
              "passToken",
              "userId",
              "kpn",
              "clientid",
              "client_key",
            ]),
          },
          receiveTimeout: _shortTimeout,
        ),
      );
    } on DioException catch (e) {
      throw CoreError("快手 web_st 换取失败：${e.message}");
    }
    _mergeSetCookies(jar, response);
    // 正常情况下 web_st 通过 Set-Cookie 下发；若只在响应体里也兜底接住
    final stKey = "${sid}_st";
    if (!jar.containsKey(stKey)) {
      final data = response.data;
      if (data is Map) {
        final bodySt = data[stKey]?.toString() ?? "";
        if (bodySt.isNotEmpty) {
          jar[stKey] = bodySt;
        }
      }
    }
    if (!jar.containsKey(stKey)) {
      throw CoreError("快手 web_st 换取失败：接口未下发凭证");
    }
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

  /// 汇总响应 Set-Cookie 进 jar（同名后者覆盖）
  void _mergeSetCookies(Map<String, String> jar, Response response) {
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
        jar[name] = value;
      }
    }
  }

  /// 从 jar 按给定顺序拼 Cookie 请求头（jar 里有但不在此列的不发送）
  String _jarCookieHeader(Map<String, String> jar, List<String> names) {
    return names
        .where(jar.containsKey)
        .map((name) => "$name=${jar[name]}")
        .join("; ");
  }
}
