import 'dart:convert';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/core_error.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:test/test.dart';

// 仅替换外部 HTTP 响应，保留房间请求、Cookie 和页面解析的真实调用链。
void mockHttp(Response<dynamic> Function(RequestOptions) respond) {
  HttpClient.instance.dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(respond(options));
      },
    ),
  );
}

const roomState =
    r'{"state":{"appStore":{},"roomStore":{"roomInfo":{"room":{"id_str":"123","status":2,"title":"测试直播"},"partition_road_map":{"partition":{"id_str":"100","type":1,"title":"游戏"},"sub_partition":{"partition":{"id_str":"200","type":2,"title":"射击"}}}}}}}';

String roomPage(String state) =>
    '<script>self.__next_f.push([1,${jsonEncode('7:$state\n')}])</script>';

Response<dynamic> response(
  RequestOptions options,
  dynamic data, {
  Map<String, List<String>>? headers,
}) => Response(
  requestOptions: options,
  statusCode: 200,
  data: data,
  headers: Headers.fromMap(headers ?? {}),
);

class _AccountRoom extends DouyinSite {
  final gate = Completer<void>();
  int calls = 0;
  @override
  Future<LiveRoomDetail> getRoomDetailByWebRid(String webRid) async {
    calls++;
    await gate.future;
    return LiveRoomDetail(roomId: webRid, title: '', cover: '', userName: '',
        userAvatar: '', online: 0, status: false, url: '');
  }
}

void main() {
  test('账号改变后不共享上一账号仍在进行的详情请求', () async {
    final site = _AccountRoom()..cookie = 'a';
    final first = site.getRoomDetail(roomId: '123');
    site.cookie = 'b';
    final second = site.getRoomDetail(roomId: '123');
    expect(site.calls, 2);
    site.gate.complete();
    await Future.wait([first, second]);
  });
  late Dio original;
  setUp(() {
    CoreLog.enableLog = false;
    original = HttpClient.instance.dio;
    HttpClient.instance.dio = Dio();
  });
  tearDown(() {
    HttpClient.instance.dio.close();
    HttpClient.instance.dio = original;
  });

  test('读取完整 Next 数据对象，不依赖旧正则的尾部数组格式', () async {
    mockHttp(
      (options) => response(
        options,
        options.method == 'HEAD' ? '' : roomPage(roomState),
      ),
    );
    final category = await DouyinSite().getRoomGameCategory('557481980778');
    expect(category?.id, '200,2');
    expect(category?.parentId, '100,1');
    expect(category?.name, '射击');
  });

  test('数据字符串内的括号和转义字符不截断房间对象', () async {
    final state = roomState.replaceFirst('测试直播', r'标题 } ] \" 直播');
    mockHttp(
      (options) =>
          response(options, options.method == 'HEAD' ? '' : roomPage(state)),
    );
    expect(
      (await DouyinSite().getRoomGameCategory('557481980778'))?.id,
      '200,2',
    );
  });

  test('读取页面实际使用的 pace 数据通道', () async {
    mockHttp(
      (options) => response(
        options,
        options.method == 'HEAD'
            ? ''
            : roomPage(roomState).replaceAll('__next_f', '__pace_f'),
      ),
    );
    expect(
      (await DouyinSite().getRoomGameCategory('557481980778'))?.id,
      '200,2',
    );
  });

  test('HEAD 未发放 Cookie 时网页请求仍保留已有账号会话', () async {
    final site = DouyinSite()..cookie = 'ttwid=user; sessionid=account';
    mockHttp((options) {
      if (options.method == 'HEAD') return response(options, '');
      expect(options.headers['Cookie'], contains('ttwid=user'));
      expect(options.headers['Cookie'], contains('sessionid=account'));
      return response(options, roomPage(roomState));
    });
    expect((await site.getRoomGameCategory('557481980778'))?.id, '200,2');
  });

  test('HEAD 新会话与已有账号 Cookie 合并，不带入响应属性', () async {
    final site = DouyinSite()..cookie = 'ttwid=old; sessionid=account';
    mockHttp((options) {
      if (options.method == 'HEAD') {
        return response(
          options,
          '',
          headers: {
            'set-cookie': [
              'ttwid=fresh; Path=/; HttpOnly',
              '__ac_nonce=nonce; Path=/',
              'other=ignored',
            ],
          },
        );
      }
      expect(options.headers['Cookie'], contains('ttwid=fresh'));
      expect(options.headers['Cookie'], contains('sessionid=account'));
      expect(options.headers['Cookie'], contains('__ac_nonce=nonce'));
      expect(options.headers['Cookie'], isNot(contains('Path=')));
      expect(options.headers['Cookie'], isNot(contains('other=')));
      return response(options, roomPage(roomState));
    });
    expect((await site.getRoomGameCategory('557481980778'))?.id, '200,2');
  });

  test('验证页面不交给 JSON 解码，返回可识别的房间数据错误', () async {
    mockHttp((options) => response(options, '<html>captcha 验证页面</html>'));
    await expectLater(
      DouyinSite().getRoomGameCategory('557481980778'),
      throwsA(isA<CoreError>()),
    );
  });

  test('网页兜底也失败时保留接口的原始错误码', () async {
    HttpClient.instance.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.uri.path == '/webcast/room/web/enter/') {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(requestOptions: options, statusCode: 503),
              ),
            );
          } else {
            handler.resolve(response(options, '<html>captcha</html>'));
          }
        },
      ),
    );
    await expectLater(
      DouyinSite().getRoomDetailByWebRid('557481980778'),
      throwsA(isA<CoreError>().having((e) => e.statusCode, '原始错误码', 503)),
    );
  });

  test('接口卡住时直接读取房间页，并取消仍在等待的接口请求', () async {
    final apiStarted = Completer<void>();
    CancelToken? apiCancel;
    var visitorHeadRequests = 0;
    HttpClient.instance.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.uri.path == '/webcast/room/web/enter/') {
          apiCancel = options.cancelToken;
          apiStarted.complete();
          final cancelled = await apiCancel!.whenCancel;
          handler.reject(cancelled);
          return;
        }
        if (options.method == 'HEAD') visitorHeadRequests++;
        handler.resolve(response(options, roomPage(roomState)));
      },
    ));
    final site = DouyinSite()..apiDetailBudget = const Duration(seconds: 5);
    final pending = site.getRoomDetail(roomId: '123');
    await apiStarted.future;
    final detail = await pending.timeout(const Duration(seconds: 3));
    expect(detail.status, isTrue);
    expect(site.takeLastDetailTrace('123')?.source, 'html');
    expect(visitorHeadRequests, 0);
    expect(apiCancel?.isCancelled, isTrue);
  });

  test('轻量状态接口连接失败时从有效房间页更新关注状态', () async {
    HttpClient.instance.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.uri.path == '/webcast/room/web/enter/') {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ));
          return;
        }
        handler.resolve(response(options, roomPage(roomState)));
      },
    ));
    final status = await DouyinSite().getFollowStatus(roomId: '123');
    expect(status.isLive, isTrue);
    expect(status.title, '测试直播');
  });

  test('明确的请求错误不重复整个房间加载流程', () async {
    final site = _PermanentFailureSite();
    await expectLater(
      site.getRoomDetail(roomId: '557481980778'),
      throwsA(isA<CoreError>()),
    );
    expect(site.attempts, 1);
  });

  test('命中验证码中间页立即识别为风控，跳过无效访客重试并在冷却期内避免重复网页探测', () async {
    var htmlGets = 0;
    var visitorHeads = 0;
    const challengeHtml =
        '<html><head><title>验证码中间页</title></head><body>verifycenter</body></html>';
    HttpClient.instance.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'HEAD') {
            visitorHeads++;
            handler.resolve(response(options, ''));
            return;
          }
          if (options.uri.path == '/webcast/room/web/enter/') {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          htmlGets++;
          handler.resolve(response(options, challengeHtml));
        },
      ),
    );

    final now = DateTime(2026, 12, 8, 22, 0, 0);
    final site = DouyinSite(strictQuality: true)..clock = () => now;
    await expectLater(
      site.getRoomDetailByWebRid('557481980778'),
      throwsA(
        isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.connection),
      ),
    );
    // 遇到验证码中间页直接中止 HTML 重试，不浪费二次 HEAD + GET。
    expect(htmlGets, 1);
    expect(visitorHeads, 0);

    // 冷却期内 getPlayQualites 已有可用低档时，不再发额外验证码 HTML 请求。
    final detail = LiveRoomDetail(
      roomId: '557481980778',
      title: 'live',
      cover: '',
      userName: 'anchor',
      userAvatar: '',
      online: 10,
      status: true,
      url: 'https://live.douyin.com/557481980778',
      danmakuData: DouyinDanmakuArgs(
        webRid: '557481980778',
        roomId: '999',
        userId: '1',
        cookie: 'ttwid=test',
      ),
      data: {
        'live_core_sdk_data': {
          'pull_data': {
            'options': {
              'qualities': [
                {'name': '原画', 'sdk_key': 'origin', 'level': 5},
                {'name': '蓝光', 'sdk_key': 'uhd', 'level': 4},
              ],
            },
            'stream_data': jsonEncode({
              'data': {
                'origin': {
                  'main': {'flv': 'https://cdn.test/uhd.flv'},
                },
                'uhd': {
                  'main': {'flv': 'https://cdn.test/uhd.flv'},
                },
              },
            }),
          },
        },
      },
    );
    final tiers = await site.getPlayQualites(detail: detail);
    expect(tiers.any((q) => q.isAvailable), isTrue);
    expect(htmlGets, 1);
  });

  test('strictQuality 模式下 stream_data 无法解码时可回退 flv_pull_url 不至于黑屏', () async {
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
                {'name': '原画', 'sdk_key': 'origin', 'level': 2},
                {'name': '超清', 'sdk_key': 'hd', 'level': 1},
              ],
            },
            'stream_data': 'invalid-json',
          },
        },
        'flv_pull_url': {
          'FULL_HD1': 'https://cdn.test/hd.flv',
          'SD1': 'https://cdn.test/sd.flv',
        },
      },
    );
    final tiers = await DouyinSite(strictQuality: true).getPlayQualites(detail: detail);
    expect(tiers, isNotEmpty);
    expect(tiers.first.isAvailable, isTrue);
  });
}

class _PermanentFailureSite extends DouyinSite {
  var attempts = 0;
  @override
  Future<LiveRoomDetail> getRoomDetailByWebRid(String webRid) async {
    attempts++;
    throw CoreError('错误的请求', statusCode: 400);
  }
}
