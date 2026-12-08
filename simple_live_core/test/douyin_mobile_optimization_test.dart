import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart' as core;
import 'package:simple_live_core/src/danmaku/proto/douyin.pb.dart' as pb;
import 'package:test/test.dart';

void main() {
  setUp(() {
    CoreLog.enableLog = false;
  });

  tearDown(() async {
    await DouyinSignWorker.instance.dispose();
    await DouyuSignWorker.instance.dispose();
  });

  group('P0-1: DouyinSignWorker persistent isolate', () {
    test('reuses a single warm isolate for both a_bogus and signature', () async {
      final worker = DouyinSignWorker();
      addTearDown(worker.dispose);

      await worker.warmUp();
      expect(worker.isRunning, isTrue);
      expect(worker.spawnCount, 1);

      final unsigned = Uri.https('live.douyin.com', '/webcast/room/chat/', {
        'room_id': '1234567890123456789',
        'content': '你好 👋 [比心]',
        'msToken': 'tok-123',
      });
      final signedUrl = await DouyinSign.getAbogusUrlAsync(
        unsigned.toString(),
        DouyinSign.defaultUserAgent,
        worker: worker,
      );
      final parsed = Uri.parse(signedUrl);
      expect(parsed.queryParameters['msToken'], 'tok-123');
      expect(parsed.queryParameters['content'], '你好 👋 [比心]');
      expect(parsed.queryParameters['a_bogus'], isNotEmpty);

      final sig = await DouyinSign.getSignatureAsync(
        '7376429659866598196',
        '123456789012',
        worker: worker,
      );
      expect(sig, isNotEmpty);
      expect(sig.contains('-'), isFalse);
      expect(sig.contains('='), isFalse);
      expect(worker.spawnCount, 1);

      await worker.dispose();
      expect(worker.isRunning, isFalse);

      // Re-spawns cleanly after explicit dispose.
      final sigAfterRestart = await DouyinSign.getSignatureAsync(
        '7376429659866598196',
        '123456789012',
        worker: worker,
      );
      expect(sigAfterRestart, isNotEmpty);
      expect(worker.spawnCount, 2);
    });

    test('DouyuSignWorker reuses a single warm isolate and evaluates ub98484234',
        () async {
      final worker = DouyuSignWorker();
      addTearDown(worker.dispose);

      await worker.warmUp();
      expect(worker.isRunning, isTrue);
      expect(worker.spawnCount, 1);

      const sampleScript =
          'function ub98484234(e,t,n){return "v=1&did="+t+"&tt="+n+"&sign="+CryptoJS.MD5(e+t+n).toString();}';
      final res1 = await DouyuSign.getSignAsync(
        sampleScript,
        '7777',
        worker: worker,
      );
      final res2 = await worker.getSign(sampleScript, '8888');
      expect(res1, contains('did=10000000000000000000000000001501'));
      expect(res2, contains('sign='));
      expect(res1, isNot(res2));
      expect(worker.spawnCount, 1);
    });

    test('falls back to synchronous signing when worker times out', () async {
      final worker = DouyinSignWorker(timeout: Duration.zero);
      addTearDown(worker.dispose);

      final signed = await DouyinSign.getAbogusUrlAsync(
        'https://live.douyin.com/webcast/room/web/enter/?web_rid=123',
        DouyinSign.defaultUserAgent,
        worker: worker,
      );
      expect(Uri.parse(signed).queryParameters['a_bogus'], isNotEmpty);

      final sig = await DouyinSign.getSignatureAsync(
        '7376429659866598196',
        '123456789012',
        worker: worker,
      );
      expect(sig, isNotEmpty);
      expect(sig.contains('-'), isFalse);
      expect(sig.contains('='), isFalse);
    });
  });

  group('P0-3 & P1-4: DouyinSite budget & API stream_data decoding', () {
    late Dio original;
    setUp(() {
      original = core.HttpClient.instance.dio;
      core.HttpClient.instance.dio = Dio();
    });
    tearDown(() {
      core.HttpClient.instance.dio.close(force: true);
      core.HttpClient.instance.dio = original;
    });

    test('API failure cuts over directly to HTML without blind outer retry',
        () async {
      var apiCalls = 0;
      var htmlCalls = 0;
      final state = {
        'state': {
          'roomStore': {
            'roomInfo': {
              'room': {
                'id_str': '999',
                'status': 2,
                'title': 'HTML 兜底房',
                'cover': {
                  'url_list': ['https://example.com/cover.jpg'],
                },
                'owner': {
                  'nickname': '主播',
                  'signature': '',
                  'avatar_thumb': {
                    'url_list': ['https://example.com/avatar.jpg'],
                  },
                },
                'room_view_stats': {'display_value': 10},
                'stream_url': {},
              },
            },
          },
        },
      };
      final html =
          '<script>self.__next_f.push([1,${jsonEncode('7:${jsonEncode(state)}\n')}])</script>';

      core.HttpClient.instance.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.path == '/webcast/room/web/enter/') {
              apiCalls++;
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            if (options.method == 'HEAD') {
              handler.resolve(Response(requestOptions: options, data: ''));
              return;
            }
            htmlCalls++;
            handler.resolve(Response(requestOptions: options, data: html));
          },
        ),
      );

      final site = DouyinSite();
      final detail = await site.getRoomDetail(roomId: '557481980778');
      expect(detail.title, 'HTML 兜底房');
      expect(apiCalls, 1);
      expect(htmlCalls, 1);

      final trace = site.takeLastDetailTrace('557481980778');
      expect(trace, isNotNull);
      expect(trace!.source, 'html');
      expect(trace.usedFallback, isTrue);
    });

    test('getTextBounded caps oversized chunked HTML stream cleanly', () async {
      core.HttpClient.instance.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final chunks = Stream<Uint8List>.fromIterable(
              List<Uint8List>.generate(
                20,
                (_) => Uint8List.fromList(utf8.encode('0123456789abcdef')),
              ),
            );
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: options,
                statusCode: 200,
                data: ResponseBody(chunks, 200),
              ),
            );
          },
        ),
      );

      final result = await core.HttpClient.instance.getTextBounded(
        'https://live.douyin.com/557481980778',
        maxBytes: 40,
      );
      expect(utf8.encode(result).length, 40);
      expect(result.length, 40);
    });

    test('API path eagerly decodes double-encoded/BOM stream_data and selects web_stream_url when needed',
        () async {
      final innerStream = jsonEncode({
        'data': {
          'origin': {
            'main': {'flv': 'https://cdn.test/origin.flv'},
          },
          'hd': {
            'main': {'flv': 'https://cdn.test/hd.flv'},
          },
        },
      });
      final doubleEncodedWithBom = '\uFEFF${jsonEncode(innerStream)}';

      core.HttpClient.instance.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'status_code': 0,
                  'data': {
                    'data': [
                      {
                        'id_str': '987654321',
                        'status': 2,
                        'title': 'API 直解房',
                        'cover': {
                          'url_list': ['https://example.com/c.jpg'],
                        },
                        'owner': {
                          'nickname': '主播',
                          'avatar_thumb': {
                            'url_list': ['https://example.com/a.jpg'],
                          },
                        },
                        'room_view_stats': {'display_value': 99},
                        'stream_url': {
                          'live_core_sdk_data': {
                            'pull_data': {
                              'options': {
                                'qualities': [
                                  {'name': '原画', 'sdk_key': 'origin', 'level': 5},
                                  {'name': '超清', 'sdk_key': 'hd', 'level': 3},
                                ],
                              },
                              'stream_data': doubleEncodedWithBom,
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              ),
            );
          },
        ),
      );

      final site = DouyinSite();
      final detail = await site.getRoomDetailByWebRid('610094830592');
      final pullData = (detail.data as Map)['live_core_sdk_data']['pull_data'];
      expect(pullData['stream_data'], isA<Map>());

      final qualities = await site.getPlayQualites(detail: detail);
      expect(qualities.map((q) => q.quality), ['原画', '超清']);
      final urls = await site.getPlayUrls(
        detail: detail,
        quality: qualities.first,
      );
      expect(urls.urls, ['https://cdn.test/origin.flv']);
    });

    test('API missing fallback pull maps does not throw in getPlayQualites',
        () async {
      final detail = LiveRoomDetail(
        roomId: '1',
        title: '',
        cover: '',
        userName: '',
        userAvatar: '',
        online: 0,
        status: true,
        url: '',
        data: {
          'live_core_sdk_data': {
            'pull_data': {
              'options': {
                'qualities': [
                  {'name': '原画', 'sdk_key': 'origin', 'level': 5},
                ],
              },
              'stream_data': r'$deadbeef',
            },
          },
        },
      );
      final qualities = await DouyinSite().getPlayQualites(detail: detail);
      expect(qualities, isEmpty);
    });
  });

  group('P1-3: DouyinDanmaku frame batching', () {
    test('emits single batch callback for multi-message frame while skipping corrupt payloads',
        () {
      final danmaku = DouyinDanmaku();
      final batches = <List<LiveMessage>>[];
      final singles = <LiveMessage>[];
      danmaku.onMessageBatch = batches.add;
      danmaku.onMessage = singles.add;

      final response = pb.Response()
        ..messagesList.addAll([
          pb.Message()
            ..method = 'WebcastChatMessage'
            ..payload = (pb.ChatMessage()..content = '第一条').writeToBuffer(),
          pb.Message()
            ..method = 'WebcastChatMessage'
            ..payload = [0xff],
          pb.Message()
            ..method = 'WebcastChatMessage'
            ..payload = (pb.ChatMessage()..content = '第二条').writeToBuffer(),
          pb.Message()
            ..method = 'WebcastRoomUserSeqMessage'
            ..payload =
                (pb.RoomUserSeqMessage()..totalUser = Int64(88)).writeToBuffer(),
        ]);

      danmaku.decodeMessage(
        (pb.PushFrame()..payload = gzip.encode(response.writeToBuffer()))
            .writeToBuffer(),
      );

      expect(singles, isEmpty);
      expect(batches.length, 1);
      expect(batches.single.length, 3);
      expect(batches.single[0].message, '第一条');
      expect(batches.single[1].message, '第二条');
      expect(batches.single[2].type, LiveMessageType.online);
      expect(batches.single[2].data, 88);
    });
  });
}
