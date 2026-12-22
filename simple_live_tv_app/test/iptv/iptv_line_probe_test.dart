import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/services/iptv_line_probe.dart';

void main() {
  // 禁用 flutter_test 默认的 HTTP 拦截，允许访问本机临时服务器
  HttpOverrides.global = null;

  late HttpServer server;
  late String base;

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = "http://${server.address.address}:${server.port}";
    server.listen((req) async {
      final res = req.response;
      switch (req.uri.path) {
        case "/ok.m3u8":
          res.write("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nmedia.m3u8\n");
        case "/media.m3u8":
          res.write("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg.ts\n");
        case "/seg.ts":
          res.add(Uint8List.fromList(List.filled(376, 0x47)));
        case "/403":
          res.statusCode = 403;
          res.write("forbidden");
        case "/html":
          res.write("<!DOCTYPE html><html><body>blocked</body></html>");
        case "/text":
          res.write("此ID违规，请更换线路");
        case "/broken.m3u8":
          res.write("#EXTM3U\n#EXTINF:6,\nmissing.ts\n");
        case "/direct.ts":
          res.add(Uint8List.fromList(List.filled(376, 0x47)));
        default:
          res.statusCode = 404;
      }
      await res.close();
    });
  });

  tearDownAll(() async {
    await server.close(force: true);
  });

  Future<IptvLineProbeResult> probePath(String path) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
    ));
    try {
      return await IptvLineProbe.probe(dio, "$base$path");
    } finally {
      dio.close();
    }
  }

  test('m3u8 主清单 → 子清单 → 分片可取，判可播', () async {
    final r = await probePath("/ok.m3u8");
    expect(r.status, 1, reason: r.detail);
    expect(r.detail, "ok");
  });

  test('直接返回 TS 字节，判可播', () async {
    final r = await probePath("/direct.ts");
    expect(r.status, 1, reason: r.detail);
  });

  test('HTTP 403 判不可用，不再当绿色', () async {
    final r = await probePath("/403");
    expect(r.status, 3);
    expect(r.detail, contains("403"));
  });

  test('200 返回 HTML 错误页判不可用', () async {
    final r = await probePath("/html");
    expect(r.status, 3);
  });

  test('200 返回纯文字判不可用', () async {
    final r = await probePath("/text");
    expect(r.status, 3);
  });

  test('m3u8 主清单 200 但分片 404，判不可用', () async {
    final r = await probePath("/broken.m3u8");
    expect(r.status, 3);
    expect(r.detail, contains("404"));
  });

  test('连接失败判不可用', () async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 1),
      receiveTimeout: const Duration(seconds: 1),
    ));
    try {
      final r = await IptvLineProbe.probe(dio, "http://127.0.0.1:1/dead.m3u8");
      expect(r.status, 3);
    } finally {
      dio.close();
    }
  });

  test('probeAll 逐条回调全部线路结果，取消后不再回调', () async {
    final urls = [
      "$base/ok.m3u8",
      "$base/403",
      "$base/direct.ts",
      "$base/broken.m3u8",
    ];
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
    ));
    try {
      final got = <String, int>{};
      await IptvLineProbe.probeAll(
        dio,
        urls,
        concurrency: 4,
        isCancelled: () => false,
        onResult: (url, result) => got[url] = result.status,
      );
      expect(got.length, 4);
      expect(got["$base/ok.m3u8"], 1);
      expect(got["$base/direct.ts"], 1);
      expect(got["$base/403"], 3);
      expect(got["$base/broken.m3u8"], 3);

      var callbacks = 0;
      await IptvLineProbe.probeAll(
        dio,
        urls,
        concurrency: 2,
        isCancelled: () => true,
        onResult: (_, __) => callbacks++,
      );
      expect(callbacks, 0);
    } finally {
      dio.close();
    }
  });
}