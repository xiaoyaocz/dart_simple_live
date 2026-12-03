import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';
import 'package:simple_live_app/widgets/net_image.dart';

/// 构造带合法头部的测试字节。
Uint8List _bytes(List<int> head, {int total = 64, int fill = 0}) {
  final data = Uint8List(total)..fillRange(0, total, fill);
  data.setRange(0, head.length, head);
  return data;
}

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('错误响应、重定向和限时下载不会卡住图片队列', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAAARnQU1B'
      'AACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAALSURBVBhXY2AAAgAABQABqtXIUQAAAABJRU5ErkJggg==',
    );
    server.listen((request) {
      final response = request.response;
      final path = request.uri.path;
      if (path.startsWith('/healthy')) {
        response.add(png);
        unawaited(response.close());
      } else if (!path.startsWith('/headers')) {
        response.bufferOutput = false;
        if (path.startsWith('/error')) {
          response.statusCode = HttpStatus.serviceUnavailable;
        } else if (path == '/redirect') {
          response.statusCode = HttpStatus.found;
          response.headers.set(HttpHeaders.locationHeader, '/healthy-redirect');
        } else if (path == '/oversized') {
          response.contentLength = 25 * 1024 * 1024;
        }
        response.write('partial body');
        unawaited(response.flush().catchError((Object _) {}));
      }
    });

    Future<Object?> load(String path) {
      final provider = AsyncCachedNetworkImageProvider(
        'http://127.0.0.1:${server.port}/$path',
      );
      final stream = provider.resolve(ImageConfiguration.empty);
      final result = Completer<Object?>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (image, _) {
          stream.removeListener(listener);
          image.dispose();
          result.complete(null);
        },
        onError: (error, _) {
          stream.removeListener(listener);
          result.complete(error);
        },
      );
      stream.addListener(listener);
      return result.future;
    }

    await HttpOverrides.runWithHttpOverrides(() async {
      final stalled = List.generate(4, (i) => load('error-$i'));
      expect(await load('healthy').timeout(const Duration(seconds: 3)), isNull);
      expect(await Future.wait(stalled), everyElement(isA<StateError>()));
      expect(
          await load('redirect').timeout(const Duration(seconds: 3)), isNull);
      expect(await load('oversized').timeout(const Duration(seconds: 3)),
          isA<StateError>());

      final timedOut = [
        load('headers-1'),
        load('headers-2'),
        load('body-1'),
        load('body-2'),
      ];
      expect(
          await load('healthy-after-timeout').timeout(
            const Duration(seconds: 16),
          ),
          isNull);
      expect(await Future.wait(timedOut).timeout(const Duration(seconds: 15)),
          everyElement(isA<TimeoutException>()));
    }, _LoopbackHttpOverrides());
  });

  group('图片字节校验', () {
    test('常见图片头放行', () {
      expect(looksLikeImageBytes(_bytes([0xFF, 0xD8, 0xFF, 0xE0])), isTrue);
      expect(looksLikeImageBytes(_bytes([0x89, 0x50, 0x4E, 0x47])), isTrue);
      expect(looksLikeImageBytes(_bytes([0x47, 0x49, 0x46, 0x38])), isTrue);
      expect(
        looksLikeImageBytes(_bytes([
          0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, //
          0x57, 0x45, 0x42, 0x50,
        ])),
        isTrue,
      );
    });

    test('空内容与超短内容直接拒绝', () {
      expect(looksLikeImageBytes(Uint8List(0)), isFalse);
      expect(
          looksLikeImageBytes(_bytes([0xFF, 0xD8, 0xFF], total: 16)), isFalse);
    });

    test('HTML 错误页、纯文本被拒绝', () {
      final html = Uint8List.fromList(
        '<html><head><title>403 Forbidden</title></head></html>'.codeUnits,
      );
      expect(looksLikeImageBytes(html), isFalse);
      expect(looksLikeImageBytes(Uint8List.fromList('not an image'.codeUnits)),
          isFalse);
    });

    test('零字节填充的文件不算图片', () {
      expect(looksLikeImageBytes(Uint8List(4096)), isFalse);
    });
  });

  group('缓存原子写入', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('sl_img_cache_');
    });

    tearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    test('写完即完整，且不留下 .part 临时文件', () async {
      final file = File('${dir.path}/avatar');
      final payload = _bytes([0xFF, 0xD8, 0xFF, 0xE0], total: 2048);
      await writeImageCacheAtomically(file, payload);

      expect(await file.exists(), isTrue);
      expect(await file.length(), payload.length);
      expect(await File('${file.path}.part').exists(), isFalse);

      final read = await file.readAsBytes();
      expect(read, orderedEquals(payload));
    });

    test('覆盖已有条目时不会残留旧内容或临时文件', () async {
      final file = File('${dir.path}/avatar');
      await writeImageCacheAtomically(
          file, _bytes([0xFF, 0xD8, 0xFF], total: 512, fill: 1));
      final fresh = _bytes([0x89, 0x50, 0x4E, 0x47], total: 300, fill: 7);
      await writeImageCacheAtomically(file, fresh);

      expect(await file.readAsBytes(), orderedEquals(fresh));
      expect(await File('${file.path}.part').exists(), isFalse);
    });

    test('并发写同一路径后文件仍是完整数据', () async {
      final file = File('${dir.path}/avatar');
      final payload = _bytes([0xFF, 0xD8, 0xFF], total: 4096, fill: 3);
      await Future.wait([
        writeImageCacheAtomically(file, payload),
        writeImageCacheAtomically(file, payload),
        writeImageCacheAtomically(file, payload),
      ]);

      expect(await file.length(), payload.length);
      expect(await file.readAsBytes(), orderedEquals(payload));
      expect(await File('${file.path}.part').exists(), isFalse);
    });
  });

  group('NetImage 渲染路径', () {
    testWidgets('自建缓存分支使用轻量 Image 而不是 ExtendedImage', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Center(
            child: NetImage(
              'https://example.com/a.jpg',
              width: 48,
              height: 48,
              borderRadius: 24,
              cacheWidth: 128,
              asyncDiskCache: true,
            ),
          ),
        ),
      ));
      await tester.pump();

      expect(find.byType(Image), findsOneWidget);
      // 圆角仍然保留，视觉不变。
      expect(find.byType(ClipRRect), findsOneWidget);

      // 网络在测试环境必然失败，走 errorBuilder，不应该把异常抛给上层。
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });
}
