import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// 线路探活结果
class IptvLineProbeResult {
  /// 1=可播（快），2=可播（慢），3=不可用
  final int status;

  /// 整条链路耗时（毫秒）
  final int latencyMs;

  /// 结果说明：ok / HTTP 403 / 非视频内容 / 子清单 404 …
  final String detail;

  const IptvLineProbeResult(this.status, this.latencyMs, this.detail);
}

/// 线路真实可播性探测：绿色只代表「确有直播流」，而不是「服务器有响应」。
///
/// 判定规则（与 tools/iptv/02_probe_streams.py 同一口径）：
/// 1. 只认 HTTP 200/206，403/404/400/500 等错误码一律判红；
/// 2. 200 但返回 HTML/纯文字（如「此ID违规」）判红；
/// 3. m3u8 继续拉取子清单直到首个分片，任一环失败判红；
/// 4. 直接返回 TS/FLV/MP4 等媒体字节判可播。
class IptvLineProbe {
  /// 绿色/黄色的耗时分界
  static const int fastThresholdMs = 2000;

  /// 每条线路探测总预算（含 m3u8 子清单/分片），超时直接判不可用，
  /// 避免一条慢线路长时间占住并发通道
  static const Duration overallTimeout = Duration(seconds: 10);

  /// 默认探测并发数：worker 池模式，一条慢线路不会拖住同批其余线路
  static const int defaultConcurrency = 16;

  /// 每次请求最多读取的字节数，足够判断文件类型与取到 m3u8 首个地址
  static const int _maxBytes = 2048;

  /// m3u8 最多向下展开的层数（主清单 → 子清单 → 分片）
  static const int _maxHlsDepth = 2;

  /// 单次读取流头超时，防止服务端只回头不回体
  static const Duration _headTimeout = Duration(seconds: 5);

  /// 探测单条线路，任何异常都折算为红色结果，不向外抛出
  static Future<IptvLineProbeResult> probe(Dio dio, String url) async {
    final sw = Stopwatch()..start();
    try {
      return await _probeOnce(dio, url, sw).timeout(
        overallTimeout,
        onTimeout: () => _fail(sw, "探测超时"),
      );
    } catch (e) {
      return _fail(sw, _shortError(e));
    }
  }

  /// 并发探测一批线路：固定数量 worker 依次领取下一条，任一条慢或超时不影响其他通道；
  /// 结果逐条回调，取消后不再回调。
  static Future<void> probeAll(
    Dio dio,
    List<String> urls, {
    int concurrency = defaultConcurrency,
    required bool Function() isCancelled,
    required void Function(String url, IptvLineProbeResult result) onResult,
  }) async {
    if (urls.isEmpty || concurrency <= 0) return;
    var next = 0;
    Future<void> worker() async {
      while (!isCancelled()) {
        final index = next++;
        if (index >= urls.length) return;
        final url = urls[index];
        final result = await probe(dio, url);
        if (isCancelled()) return;
        onResult(url, result);
      }
    }

    final workerCount = concurrency < urls.length ? concurrency : urls.length;
    await Future.wait(List.generate(workerCount, (_) => worker()));
  }

  static Future<IptvLineProbeResult> _probeOnce(
    Dio dio,
    String url,
    Stopwatch sw,
  ) async {
    final resp = await _fetch(dio, url);
    if (resp == null) return _fail(sw, "无响应");
    if (resp.status != 200 && resp.status != 206) {
      return _fail(sw, "HTTP ${resp.status}");
    }
    if (resp.bytes.isEmpty) return _fail(sw, "空响应");
    if (_isHls(resp.bytes)) {
      final hls = await _verifyHls(dio, resp.url, resp.bytes, 0);
      if (!hls.ok) return _fail(sw, hls.detail);
    } else if (!_isMedia(resp.bytes)) {
      return _fail(sw, "非视频内容: ${_snippet(resp.bytes)}");
    }
    final ms = sw.elapsedMilliseconds;
    return IptvLineProbeResult(
      ms < fastThresholdMs ? 1 : 2,
      ms,
      "ok",
    );
  }

  static IptvLineProbeResult _fail(Stopwatch sw, String detail) =>
      IptvLineProbeResult(3, sw.elapsedMilliseconds, detail);

  /// 请求并读取流头；不校验状态码（4xx/5xx 也正常返回给上层判定）
  static Future<_ProbeResponse?> _fetch(Dio dio, String url) async {
    final resp = await dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
      ),
    );
    final body = resp.data;
    final status = resp.statusCode ?? 0;
    final realUrl = resp.realUri.toString();
    if (body == null) return _ProbeResponse(status, realUrl, Uint8List(0));
    final bytes = await _readHead(body.stream);
    return _ProbeResponse(status, realUrl, bytes);
  }

  /// 从响应流里读取前 [_maxBytes] 字节后立即取消：直播流不会结束，不能整体读完
  static Future<Uint8List> _readHead(Stream<Uint8List> stream) {
    final completer = Completer<Uint8List>();
    final buffer = BytesBuilder(copy: false);
    late StreamSubscription<Uint8List> sub;
    Timer? timer;

    void finish() {
      timer?.cancel();
      if (completer.isCompleted) return;
      var bytes = buffer.takeBytes();
      if (bytes.length > _maxBytes) bytes = bytes.sublist(0, _maxBytes);
      completer.complete(bytes);
    }

    void cancel() {
      sub.cancel().catchError((_) {});
    }

    timer = Timer(_headTimeout, () {
      cancel();
      if (!completer.isCompleted) {
        completer.completeError(TimeoutException("读取超时"));
      }
    });
    sub = stream.listen(
      (chunk) {
        if (completer.isCompleted) return;
        buffer.add(chunk);
        if (buffer.length >= _maxBytes) {
          cancel();
          finish();
        }
      },
      onDone: finish,
      onError: (Object e, StackTrace st) {
        timer?.cancel();
        if (!completer.isCompleted) completer.completeError(e, st);
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  /// 校验 m3u8：沿首个地址向下展开到分片，确认分片真实可取
  static Future<({bool ok, String detail})> _verifyHls(
    Dio dio,
    String url,
    Uint8List body,
    int depth,
  ) async {
    if (depth >= _maxHlsDepth) return (ok: false, detail: "m3u8 嵌套过深");
    String? child;
    final text = utf8.decode(body, allowMalformed: true).replaceFirst('\uFEFF', "");
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith("#")) continue;
      child = line;
      break;
    }
    if (child == null) return (ok: false, detail: "m3u8 无子地址");
    final childUrl = Uri.tryParse(url)?.resolve(child).toString() ?? child;
    final resp = await _fetch(dio, childUrl);
    if (resp == null) return (ok: false, detail: "子清单无响应");
    if (resp.status != 200 && resp.status != 206) {
      return (ok: false, detail: "子清单/分片 HTTP ${resp.status}");
    }
    if (resp.bytes.isEmpty) return (ok: false, detail: "分片为空");
    if (_isHls(resp.bytes)) {
      return _verifyHls(dio, resp.url, resp.bytes, depth + 1);
    }
    if (_isMedia(resp.bytes)) return (ok: true, detail: "ok");
    // 非标准分片（如加密段）：只要不是 HTML 错误页且有数据就认为可取
    if (_isHtml(resp.bytes)) return (ok: false, detail: "分片返回 HTML");
    return (ok: true, detail: "ok");
  }

  static bool _isHls(Uint8List bytes) {
    final len = bytes.length < 32 ? bytes.length : 32;
    final text = utf8
        .decode(bytes.sublist(0, len), allowMalformed: true)
        .replaceFirst('\uFEFF', "")
        .trimLeft();
    return text.startsWith("#EXTM3U");
  }

  static bool _isMedia(Uint8List bytes) {
    if (bytes.isEmpty) return false;
    // TS 包以 0x47 同步字节开头
    if (bytes[0] == 0x47) return true;
    final len = bytes.length < 64 ? bytes.length : 64;
    final head = latin1.decode(bytes.sublist(0, len));
    return head.contains("FLV") ||
        head.contains("ftyp") ||
        head.contains("styp") ||
        head.contains("moof") ||
        head.contains("mdat");
  }

  static bool _isHtml(Uint8List bytes) {
    final len = bytes.length < 512 ? bytes.length : 512;
    final head = utf8.decode(bytes.sublist(0, len), allowMalformed: true).toLowerCase();
    return head.contains("<!doctype") ||
        head.contains("<html") ||
        head.contains("<head") ||
        head.contains("<body") ||
        head.contains("<script");
  }

  static String _snippet(Uint8List bytes) {
    final len = bytes.length < 60 ? bytes.length : 60;
    return utf8
        .decode(bytes.sublist(0, len), allowMalformed: true)
        .replaceAll(RegExp(r'\s+'), " ")
        .trim();
  }

  static String _shortError(Object e) {
    final s = e.toString().replaceAll(RegExp(r'\s+'), " ");
    return s.length > 80 ? s.substring(0, 80) : s;
  }
}

class _ProbeResponse {
  final int status;
  final String url;
  final Uint8List bytes;

  const _ProbeResponse(this.status, this.url, this.bytes);
}