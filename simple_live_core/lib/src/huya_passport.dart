import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show md5;
import 'package:dio/dio.dart';

import 'common/core_error.dart';

/// 虎牙扫码登录状态
enum HuyaQrStatus {
  /// 等待扫码 / 等待手机确认
  waiting,

  /// 已扫码，等待手机确认
  scanned,

  /// 二维码已过期，需要重新生成
  expired,

  /// 登录成功，携带换到的 Cookie
  success,

  /// 未知错误
  error,
}

/// 虎牙扫码轮询单次返回
class HuyaQrPollResult {
  const HuyaQrPollResult(
    this.status, {
    this.message = '',
    this.cookie = '',
  });

  final HuyaQrStatus status;
  final String message;

  /// 登录成功时携带的完整 Cookie 串
  final String cookie;
}

/// 虎牙二维码登录（网页端 UDB SDK 协议）。
///
/// 登录页走 HyUDBWebSDK，底层是把签名 JSON POST 到 udblgn.huya.com：
/// - POST /qrLgn/getQrId 获取 qrId
/// - GET  /qrLgn/getQrImg?k=qrId&appId=5002 获取二维码图片
/// - POST /qrLgn/tryQrLogin 轮询状态：stage 0/4 未扫码，1/10 已扫码待确认，
///   2/3 确认成功，5/6 过期，7 取消授权，8 账号异常
/// - 确认成功后访问登录回调地址，合并 Set-Cookie 得到登录态 Cookie
class HuyaPassport {
  HuyaPassport();

  static const _host = "https://udblgn.huya.com";
  static const _appId = "5002";
  static const _version = "2.6";
  static const _appKey = "bfd434f70d40433c6b57a781dbcee91a";
  static const _timeout = Duration(seconds: 15);
  static const _behavior = '{"user_action":[],"enterTime":0}';

  static const _userAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36 Edg/125.0.0.0";

  final Map<String, String> _jar = <String, String>{};
  final Random _random = Random();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: _timeout,
      sendTimeout: _timeout,
      receiveTimeout: _timeout,
      headers: {
        "user-agent": _userAgent,
        "referer": "https://www.huya.com/",
      },
    ),
  );

  String get _appSign => md5
      .convert(utf8.encode("${_appId}_${_version}_$_appKey"))
      .toString();

  /// 生成登录二维码，返回 qrId 与 base64 编码的 PNG 图片
  Future<Map<String, String>> startQr() async {
    final data = await _postSigned(
      "/qrLgn/getQrId",
      uri: "70001",
      data: {
        "behavior": Uri.encodeComponent(_behavior),
        "type": "",
        "domainList": "",
        "page": "https://www.huya.com/",
      },
    );
    final qrId = data["qrId"]?.toString() ?? "";
    if (qrId.isEmpty) {
      throw CoreError("虎牙未返回二维码标识");
    }
    final imageData = await _fetchQrImage(qrId);
    return {"qrId": qrId, "imageData": imageData};
  }

  /// 轮询扫码状态；确认成功时自动完成登录回调并返回 Cookie
  Future<HuyaQrPollResult> pollQr(String qrId) async {
    final data = await _postSigned(
      "/qrLgn/tryQrLogin",
      uri: "70003",
      data: {
        "qrId": qrId,
        "remember": 1,
        "domainList": "",
        "behavior": Uri.encodeComponent(_behavior),
        "page": "https://www.huya.com/",
      },
    );
    final stageRaw = data["stage"];
    final stage = stageRaw is num
        ? stageRaw.toInt()
        : int.tryParse(stageRaw?.toString() ?? "") ?? -1;
    switch (stage) {
      case 0:
      case 4:
        return const HuyaQrPollResult(HuyaQrStatus.waiting);
      case 1:
      case 10:
        return const HuyaQrPollResult(HuyaQrStatus.scanned);
      case 2:
      case 3:
        final cookie = await _completeLogin(
          data["loginTime"]?.toString() ?? "",
          data["sign"]?.toString() ?? "",
        );
        return HuyaQrPollResult(HuyaQrStatus.success, cookie: cookie);
      case 5:
        return const HuyaQrPollResult(
          HuyaQrStatus.expired,
          message: "二维码已过期",
        );
      case 6:
        return const HuyaQrPollResult(
          HuyaQrStatus.expired,
          message: "二维码已失效",
        );
      case 7:
        return const HuyaQrPollResult(
          HuyaQrStatus.error,
          message: "已取消登录授权",
        );
      case 8:
        return const HuyaQrPollResult(
          HuyaQrStatus.error,
          message: "扫码账号异常",
        );
      default:
        return HuyaQrPollResult(
          HuyaQrStatus.error,
          message: "扫码登录失败（stage=$stage）",
        );
    }
  }

  /// 关闭底层客户端（页面退出时调用）
  void dispose() {
    _dio.close(force: true);
  }

  Future<String> _fetchQrImage(String qrId) async {
    late Response<List<int>> response;
    try {
      response = await _dio.get<List<int>>(
        "$_host/qrLgn/getQrImg",
        queryParameters: {"k": qrId, "appId": _appId},
        options: Options(responseType: ResponseType.bytes),
      );
    } on DioException catch (e) {
      throw CoreError("获取虎牙登录二维码失败：${e.message}");
    }
    final bytes = response.data ?? const <int>[];
    if (bytes.length < 8 || bytes[0] != 0x89 || bytes[1] != 0x50) {
      throw CoreError("获取虎牙登录二维码失败：图片数据异常");
    }
    return base64Encode(bytes);
  }

  /// 按 UDB Web SDK 的 JSON 协议发签名请求，返回响应里的 data 对象
  Future<Map<String, dynamic>> _postSigned(
    String path, {
    required String uri,
    required Map<String, dynamic> data,
  }) async {
    final url = "$_host$path";
    final guid = _randomHex32();
    final requestId = _randomHex32();
    final context = "$uri-$guid--$guid";
    final body = <String, dynamic>{
      "url": url,
      "method": "post",
      "uri": uri,
      "version": _version,
      "context": context,
      "appId": _appId,
      "appSign": _appSign,
      "authId": "",
      "sdid": "",
      "lcid": 2052,
      "byPass": 3,
      "requestId": requestId,
      "data": data,
    };
    late Response response;
    try {
      response = await _dio.post(
        url,
        data: body,
        options: Options(
          responseType: ResponseType.json,
          contentType: Headers.jsonContentType,
          headers: {
            "lcid": 2052,
            "uri": uri,
            "reqid": requestId,
            "context": context,
            if (_jar.isNotEmpty) "cookie": _cookieHeader(),
          },
        ),
      );
    } on DioException catch (e) {
      throw CoreError("请求虎牙登录接口失败：${e.message}");
    }
    _mergeSetCookies(response);
    final raw = response.data;
    if (raw is! Map) {
      throw CoreError("虎牙登录接口返回异常");
    }
    final returnCode = raw["returnCode"]?.toString() ?? "";
    final msg = raw["description"]?.toString() ?? "";
    final fallbackMsg = raw["message"]?.toString() ?? "";
    if (returnCode != "0") {
      throw CoreError(
        msg.isNotEmpty
            ? msg
            : (fallbackMsg.isNotEmpty
                ? fallbackMsg
                : "虎牙登录接口返回异常（$returnCode）"),
      );
    }
    final payload = raw["data"];
    if (payload is! Map) {
      throw CoreError("虎牙登录接口未返回数据");
    }
    return Map<String, dynamic>.from(payload);
  }

  /// 扫码确认后按网页端逻辑访问回调地址并收集 Set-Cookie
  Future<String> _completeLogin(String loginTime, String sign) async {
    var current = Uri.parse(
      "https://l.huya.com/udb_web/udbport2.php",
    ).replace(
      queryParameters: {
        "m": "HuyaLogin",
        "do": "huyaCallback",
        "loginTime": loginTime,
        "sign": sign,
      },
    );
    for (var hop = 0; hop < 6; hop++) {
      late Response response;
      try {
        response = await _dio.get(
          current.toString(),
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (_) => true,
            headers: {if (_jar.isNotEmpty) "cookie": _cookieHeader()},
          ),
        );
      } on DioException catch (e) {
        throw CoreError("完成虎牙登录回调失败：${e.message}");
      }
      _mergeSetCookies(response);
      final status = response.statusCode ?? 0;
      final location = response.headers.value("location") ?? "";
      if (status >= 300 && status < 400 && location.isNotEmpty) {
        current = current.resolve(location);
        continue;
      }
      if (status >= 400) {
        throw CoreError("虎牙登录回调失败：HTTP $status");
      }
      break;
    }
    final hasLogin = _jar.keys.any(
      (k) =>
          k == "udb_uid" ||
          k == "udb_biztoken" ||
          k == "udb_cred" ||
          k == "yyuid" ||
          k == "udb_passport",
    );
    if (!hasLogin) {
      throw CoreError("虎牙登录回调未返回登录凭证，请重试或改用手动粘贴 Cookie");
    }
    return _cookieHeader();
  }

  String _cookieHeader() {
    return _jar.entries.map((e) => "${e.key}=${e.value}").join("; ");
  }

  void _mergeSetCookies(Response response) {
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
        _jar[name] = value;
      }
    }
  }

  String _randomHex32() {
    final buffer = StringBuffer();
    for (var i = 0; i < 32; i++) {
      buffer.write(_random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }
}