import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_page.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _Settings extends AppSettingsController {
  // 测试不初始化持久化设置。
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Player implements Player {
  @override
  final _Streams stream = _Streams();
  int opens = 0;
  int failingOpens = 0;
  int jumps = 0;
  int disposes = 0;
  Completer<void>? opening;
  @override
  PlayerState state = const PlayerState(playing: true, buffering: true);
  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opens++;
    if (opens <= failingOpens) throw StateError('open failed');
    await opening?.future;
  }

  @override
  Future<void> dispose() async {
    disposes++;
  }

  @override
  Future<void> jump(int index) async {
    jumps++;
  }

  @override
  Future<void> stop() async {}
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingDanmaku extends LiveDanmaku {
  _TrackingDanmaku(this.onStart, this.onStop);
  final VoidCallback onStart;
  final VoidCallback onStop;
  @override
  int heartbeatTime = 10000;
  @override
  Future start(dynamic args) async {
    onStart();
  }

  @override
  Future stop() async {
    onStop();
  }
}

class _DanmakuTrackingHuya extends _Huya {
  int danmakuStarts = 0;
  int danmakuStops = 0;
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async =>
      _liveDetail(
        data: HuyaDanmakuArgs(ayyuid: 1, topSid: 1, subSid: 1),
      );

  @override
  LiveDanmaku getDanmaku() => _TrackingDanmaku(
        () => danmakuStarts++,
        () => danmakuStops++,
      );
}

class _AndroidRoom extends _Room {
  _AndroidRoom({super.source});
  @override
  bool get isWindowsPlayback => false;
  @override
  bool get isAndroidPlayback => true;
}

class _Streams implements PlayerStream {
  final playingEvents = StreamController<bool>.broadcast();
  final positionEvents = StreamController<Duration>.broadcast();
  @override
  Stream<bool> get playing => playingEvents.stream;
  @override
  Stream<Duration> get position => positionEvents.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => const Stream<Never>.empty();
}

class _Room extends LiveRoomController {
  _Room({Site? source})
      : super(pSite: source ?? Sites.allSites['huya']!, pRoomId: '1');
  final fake = _Player();
  int initializations = 0;
  @override
  Player get player => fake;
  @override
  Future<void> initializePlayer() async { initializations++; }
}

class _Huya extends HuyaSite {
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async => _liveDetail();
  int calls = 0;
  @override
  Future<LivePlayUrl> getPlayUrls(
      {required LiveRoomDetail detail,
      required LivePlayQuality quality}) async {
    calls++;
    return LivePlayUrl(urls: [
      'https://first/live.flv?token=new',
      'https://next/live.flv?token=new'
    ]);
  }
}

class _FlakyHuya extends HuyaSite {
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async => _liveDetail();
  int calls = 0;
  @override
  Future<LivePlayUrl> getPlayUrls(
      {required LiveRoomDetail detail,
      required LivePlayQuality quality}) async {
    calls++;
    if (calls == 1) throw StateError('暂时无法获取播放地址');
    return LivePlayUrl(urls: ['https://example.com/live.flv']);
  }
}

class _PermissionHuya extends HuyaSite {
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async => _liveDetail();
  @override
  Future<LivePlayUrl> getPlayUrls({required LiveRoomDetail detail,
      required LivePlayQuality quality}) async =>
      throw StateError('平台拒绝此画质，可能需要 VIP 播放权限，请切换 2K');
}

class _SlowHuya extends _Huya {
  Future<LiveRoomDetail>? statusRequest;
  Future<LivePlayUrl>? urlRequest;
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) =>
      statusRequest ?? super.getRoomDetail(roomId: roomId);
  @override
  Future<LivePlayUrl> getPlayUrls({required LiveRoomDetail detail,
      required LivePlayQuality quality}) =>
      urlRequest ?? super.getPlayUrls(detail: detail, quality: quality);
}

class _Bili extends BiliBiliSite {
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async => _liveDetail();
  int calls = 0;
  String? actualQuality;
  @override
  Future<LivePlayUrl> getPlayUrls(
      {required LiveRoomDetail detail,
      required LivePlayQuality quality}) async {
    calls++;
    return LivePlayUrl(urls: [
      'https://first/live.flv?token=new',
      'https://next/live.flv?token=new',
    ], actualQuality: actualQuality);
  }
}

class _Douyin extends DouyinSite {
  _Douyin({super.strictQuality});

  int refreshes = 0;
  Future<LiveRoomDetail>? pending;
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) =>
      pending ?? Future.value(_liveDetail());

  @override
  Future<LiveRoomDetail> refreshRoomDetail({required String roomId}) async {
    refreshes++;
    return (await pending) ?? _liveDetail(data: [
      LivePlayQuality(quality: '高清', sort: 1, data: ['https://fresh/low.flv']),
      LivePlayQuality(quality: '原画', sort: 2, data: ['https://fresh/live.flv']),
    ]);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({required LiveRoomDetail detail}) async =>
      detail.data as List<LivePlayQuality>;
}

class _Douyu extends DouyuSite {
  int signRefreshes = 0;
  int urlCalls = 0;

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async =>
      _liveDetail(data: 'initial_sign');

  @override
  Future<String> refreshPlaySign(String roomId) async {
    signRefreshes++;
    return 'refreshed_sign';
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    urlCalls++;
    return LivePlayUrl(urls: [
      'https://first/live.flv?sign=${detail.data}',
      'https://next/live.flv?sign=${detail.data}',
    ]);
  }
}

LiveRoomDetail _liveDetail({Object? data}) => LiveRoomDetail(roomId: '1', title: '', cover: '',
    userName: '', userAvatar: '', online: 0, status: true, url: '', data: data);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('wakelock_plus'), (_) async => null);
  setUp(() => Get.put<AppSettingsController>(_Settings()));
  tearDown(() => Get.reset());
  testWidgets('连续切线只执行最后一次排队的开流', (tester) async {
    final room = _Room();
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    final gate = room.fake.opening = Completer<void>();
    final initial = room.setPlayer();
    await tester.pump();
    expect(room.fake.opens, 1);
    room.changePlayLine(1);
    room.changePlayLine(0);
    room.changePlayLine(1);
    final latest = room.setPlayer();
    gate.complete();
    await initial;
    await latest;
    expect(room.currentLineIndex, 1);
    expect(room.fake.opens, 2);
    room.disposeStream();
  });
  testWidgets('后台暂停看门狗，返回时继续处理仍在缓冲的线路', (tester) async {
    final room = _Room();
    room.liveStatus.value = true;
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.mediaBuffering(true);
    room.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 9));
    expect(room.fake.opens, 0);
    room.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 8));
    expect(room.currentLineIndex, 1);
    expect(room.fake.opens, 1);
    room.disposeStream();
  });
  testWidgets('首次开流和同线路操作重叠时不在首帧后再次open', (tester) async {
    final room = _Room();
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;
    final gate = room.fake.opening = Completer<void>();
    room.initPlaylist(0);
    await tester.pump();
    final overlapping = room.setPlayer();
    await tester.pump();
    gate.complete();
    await tester.pump();
    await overlapping;
    expect(room.fake.opens, 1);
    room.disposeStream();
  });
  test('手动开流同样等待播放器初始化', () async {
    final room = _Room();
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;
    await room.setPlayer();
    expect(room.initializations, 1);
    expect(room.fake.opens, 1);
    room.disposeStream();
  });
  testWidgets('同一线路重复点击在原生打开完成前合并为一次，完成后可主动重试', (tester) async {
    final room = _Room();
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;
    final gate = room.fake.opening = Completer<void>();
    final first = room.setPlayer();
    final second = room.setPlayer();
    final third = room.setPlayer();
    await tester.pump();
    expect(room.fake.opens, 1);
    gate.complete();
    await tester.pump();
    await Future.wait([first, second, third]);
    room.fake.opening = null;
    await room.setPlayer();
    expect(room.fake.opens, 2);
    room.disposeStream();
  });
  testWidgets('playing 通知不是实际播放进展，进度前进后才标记已播放', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final room = _Room();
    room.initStream();
    room.fake.stream.playingEvents.add(true);
    await tester.pump();
    expect(room.hasPlayed.value, isFalse);
    room.fake.stream.positionEvents.add(const Duration(milliseconds: 100));
    await tester.pump();
    expect(room.hasPlayed.value, isTrue);
    room.disposeStream();
    await room.fake.stream.playingEvents.close();
    await room.fake.stream.positionEvents.close();
  });
  _Room stalledRoom(_SlowHuya source) {
    final room = _Room(source: Site(id: 'huya', name: '', logo: '', liveSite: source));
    room.detail.value = _liveDetail();
    room.liveStatus.value = true;
    room.qualites.add(LivePlayQuality(quality: '原画', data: {}));
    room.currentQuality = 0;
    room.currentLineIndex = 0;
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    return room;
  }
  testWidgets('状态核验期间画面恢复就不再切线', (tester) async {
    final gate = Completer<LiveRoomDetail>();
    final room = stalledRoom(_SlowHuya()..statusRequest = gate.future);
    room.mediaError('暂时断流');
    await tester.pump(const Duration(seconds: 3));
    room.fake.state = const PlayerState(playing: true, position: Duration(seconds: 1));
    gate.complete(_liveDetail());
    await tester.pump();
    expect(room.fake.opens, 0);
    expect(room.currentLineIndex, 0);
  });
  testWidgets('状态核验期间手动切线不会被迟到恢复再次切换', (tester) async {
    final gate = Completer<LiveRoomDetail>();
    final room = stalledRoom(_SlowHuya()..statusRequest = gate.future);
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    room.changePlayLine(1);
    await tester.pump();
    gate.complete(_liveDetail());
    await tester.pump();
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 1);
    room.disposeStream();
  });
  testWidgets('核验期间短暂恢复进度但再次缓冲时仍保留超时保护', (tester) async {
    final gate = Completer<LiveRoomDetail>();
    final source = _SlowHuya()..statusRequest = gate.future;
    final room = stalledRoom(source)..hasPlayed.value = true;
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 8));
    room.fake.state = const PlayerState(playing: true, buffering: true,
        position: Duration(seconds: 1));
    gate.complete(_liveDetail());
    await tester.pump();
    expect(room.fake.opens, 0);
    source.statusRequest = null;
    await tester.pump(const Duration(seconds: 8));
    expect(room.fake.opens, 1);
    room.mediaBuffering(false);
    room.disposeStream();
  });
  testWidgets('鉴权接口卡住时仍在有限等待后使用备用线路', (tester) async {
    final gate = Completer<LivePlayUrl>();
    final room = stalledRoom(_SlowHuya()..urlRequest = gate.future);
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 4));
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 1);
    gate.complete(LivePlayUrl(urls: ['https://late/live.flv']));
    await tester.pump();
    expect(room.playUrls.first, 'https://first/live.flv');
    room.disposeStream();
  });
  testWidgets('播放中卡死八秒恢复但不缩短首次起播宽限', (tester) async {
    final room = stalledRoom(_SlowHuya());
    room.hasPlayed.value = true;
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 7));
    expect(room.fake.opens, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(room.fake.opens, 1);
    room.mediaBuffering(false);
    room.disposeStream();
  });
  _Room stalledDouyin(_Douyin source, List<String> urls) {
    final room = _Room(source: Site(id: 'douyin', name: '', logo: '', liveSite: source));
    room.detail.value = _liveDetail();
    room.liveStatus.value = true;
    room.hasPlayed.value = true;
    room.qualites.add(LivePlayQuality(quality: '原画', sort: 2, data: urls));
    room.currentQuality = 0;
    room.currentLineIndex = 0;
    room.playUrls.addAll(urls);
    return room;
  }
  testWidgets('抖音开流后无进度也无缓冲通知时切换同画质备用流', (tester) async {
    final room = stalledDouyin(_Douyin(), [
      'https://first/original.flv',
      'https://next/original.m3u8',
    ]);
    room.hasPlayed.value = false;
    room.setPlayer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(room.fake.opens, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(room.fake.opens, 2);
    expect(room.currentLineIndex, 1);
    expect(room.currentQuality, 0);
    room.disposeStream();
  });
  testWidgets('抖音短缓冲不切线，持续卡住四秒直接使用同画质备用流', (tester) async {
    final gate = Completer<LiveRoomDetail>();
    final source = _Douyin()..pending = gate.future;
    final room = stalledDouyin(source, ['https://first/live.flv', 'https://next/live.m3u8']);
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 0);
    room.mediaBuffering(false);
    await tester.pump(const Duration(seconds: 5));
    expect(room.fake.opens, 0);
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 4));
    expect(room.currentLineIndex, 1);
    expect(room.fake.opens, 1);
    expect(source.refreshes, 0);
    room.mediaBuffering(false);
    room.disposeStream();
  });
  testWidgets('抖音线路用完后刷新房间，重开同一画质的新地址', (tester) async {
    final source = _Douyin();
    final room = stalledDouyin(source, ['https://expired/live.flv'])
      ..recoveryBackoffJitterMs = () => 0;
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    expect(source.refreshes, 1);
    expect(room.playUrls, ['https://fresh/live.flv']);
    expect(room.qualites[room.currentQuality].quality, '原画');
    expect(room.fake.opens, 1);
    room.mediaError('继续断流');
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(source.refreshes, 1);
    expect(room.fake.opens, 2);
    room.fake.state = const PlayerState(playing: true);
    room.mediaPosition(const Duration(seconds: 1));
    room.mediaPosition(const Duration(seconds: 11));
    room.fake.state = const PlayerState(playing: true, buffering: true);
    room.mediaError('稳定播放后再次断流');
    await tester.pump(const Duration(seconds: 3));
    expect(source.refreshes, 2);
    room.disposeStream();
  });
  testWidgets('抖音刷新地址期间手动重开同一线路，迟到响应不打断播放', (tester) async {
    final gate = Completer<LiveRoomDetail>();
    final source = _Douyin()..pending = gate.future;
    final room = stalledDouyin(source, ['https://first/live.flv']);
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    expect(source.refreshes, 1);
    room.changePlayLine(0);
    await tester.pump();
    gate.complete(_liveDetail(data: [
      LivePlayQuality(quality: '原画', sort: 2, data: ['https://late/live.flv']),
    ]));
    await tester.pump();
    expect(room.playUrls, ['https://first/live.flv']);
    expect(room.fake.opens, 1);
    room.disposeStream();
  });
  testWidgets('抖音原画复用低档时，刷新线路后显示实际档位', (tester) async {
    final source = _Douyin()
      ..pending = Future.value(_liveDetail(data: [
        LivePlayQuality(
          quality: '原画',
          sort: 2,
          data: LivePlayUrl(
            urls: ['https://fresh/1080p.flv'],
            actualQuality: '蓝光',
          ),
        ),
      ]));
    final room = stalledDouyin(source, ['https://expired/720p.flv']);
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));

    expect(room.playUrls, ['https://fresh/1080p.flv']);
    expect(room.currentQualityInfo.value, '原画（实播蓝光）');
    expect(room.qualites[room.currentQuality].quality, '原画');
    room.disposeStream();
  });
  testWidgets('Windows 抖音默认最高可用档，手选后线路和角标一致', (tester) async {
    final room = stalledDouyin(_Douyin(strictQuality: true), [
      'https://old/live.flv',
    ]);
    room.detail.value = _liveDetail(data: [
      LivePlayQuality(quality: '原画', data: <String>[], isAvailable: false),
      LivePlayQuality(quality: '蓝光', data: ['https://test/uhd.flv']),
      LivePlayQuality(quality: '超清', data: ['https://test/hd.flv']),
    ]);
    room.getPlayQualites(0);
    await tester.pump();
    expect(room.currentQuality, 1);
    expect(room.currentQualityInfo.value, '蓝光');
    expect(room.playUrls, ['https://test/uhd.flv']);

    room.selectManualQuality(0);
    await tester.pump();
    expect(room.currentQuality, 1);
    expect(room.fake.opens, 1);

    room.selectManualQuality(2);
    await tester.pump();
    expect(room.currentQuality, 2);
    expect(room.currentQualityInfo.value, '超清');
    expect(room.playUrls, ['https://test/hd.flv']);
    expect(room.fake.opens, 2);
    room.disposeStream();
  });

  testWidgets('Windows 抖音原画主线路打开失败后重试原画备用线路', (tester) async {
    final room = stalledDouyin(_Douyin(strictQuality: true), [
      'https://first/original.flv',
      'https://backup/original.flv',
    ]);
    room.fake.failingOpens = 1;
    room.selectManualQuality(0);
    await tester.pump();
    expect(room.fake.opens, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 2);
    expect(room.currentLineIndex, 1);
    expect(room.currentQuality, 0);
    expect(room.currentQualityInfo.value, '原画');
    room.disposeStream();
  });

  testWidgets('抖音原画和蓝光共用线路时，角标随手选档位更新', (tester) async {
    final room = stalledDouyin(_Douyin(), ['https://shared/live.flv']);
    room.qualites.assignAll([
      LivePlayQuality(
        quality: '原画',
        data: LivePlayUrl(
          urls: ['https://shared/live.flv'],
          actualQuality: '蓝光',
        ),
      ),
      LivePlayQuality(quality: '蓝光', data: ['https://shared/live.flv']),
    ]);

    for (final (index, label) in [
      (0, '原画（实播蓝光）'),
      (1, '蓝光'),
      (0, '原画（实播蓝光）'),
    ]) {
      room.selectManualQuality(index);
      await tester.pump();
      expect(room.currentQualityInfo.value, label);
      expect(room.playUrls, ['https://shared/live.flv']);
    }
    room.disposeStream();
  });
  testWidgets('抖音刷新返回相同线路时也更新实际档位', (tester) async {
    final source = _Douyin()
      ..pending = Future.value(_liveDetail(data: [
        LivePlayQuality(
          quality: '原画',
          sort: 2,
          data: ['https://shared/live.flv'],
        ),
      ]));
    final room = stalledDouyin(source, ['https://shared/live.flv']);
    room.qualites[0] = LivePlayQuality(
      quality: '原画',
      sort: 2,
      data: LivePlayUrl(
        urls: ['https://shared/live.flv'],
        actualQuality: '蓝光',
      ),
    );
    room.selectManualQuality(0);
    await tester.pump();
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));

    expect(source.refreshes, 1);
    expect(room.currentQualityInfo.value, '原画');
    expect(room.playUrls, ['https://shared/live.flv']);
    room.disposeStream();
  });
  test('重试当前线路必须重新打开连接', () async {
    final room = _Room();
    room.playUrls.add('https://example.com/live.flv');
    room.currentLineIndex = 0;
    room.setPlayer();
    await Future<void>.delayed(Duration.zero);
    expect(room.fake.opens, 1);
    expect(room.fake.jumps, 0);
  });
  testWidgets('首次获取播放地址失败后只重试一次并启动播放', (tester) async {
    final source = _FlakyHuya();
    final room = _Room(
        source: Site(id: 'huya', name: '', logo: '', liveSite: source));
    room.detail.value = LiveRoomDetail(
        roomId: '1',
        title: '',
        cover: '',
        userName: '',
        userAvatar: '',
        online: 0,
        status: true,
        url: '',
        data: '');
    room.qualites.add(LivePlayQuality(quality: '原画', data: {}));
    room.currentQuality = 0;

    room.getPlayUrl();
    await tester.pump();
    expect(source.calls, 1);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(source.calls, 2);
    expect(room.fake.opens, 1);
    room.disposeStream();
  });
  testWidgets('平台拒绝4K权限后显示原因而不是只留下黑屏', (tester) async {
    final source = _PermissionHuya();
    final room = _Room(source: Site(id: 'huya', name: '虎牙', logo: '', liveSite: source));
    room.detail.value = _liveDetail();
    room.qualites.add(LivePlayQuality(quality: '4K', data: 20000));
    room.currentQuality = 0;
    room.getPlayUrl(request: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(room.errorMsg.value, contains('VIP'));
    expect(room.fake.opens, 0);
    room.disposeStream();
  });
  testWidgets('首次持续缓冲8秒切换备用线路，不额外等待15秒', (tester) async {
    final room = _Room();
    room.liveStatus.value = true;
    room.playUrls.addAll([
      'https://first.example.com/live.flv',
      'https://next.example.com/live.flv'
    ]);
    room.currentLineIndex = 0;
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 7));
    expect(room.fake.opens, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(room.currentLineIndex, 1);
    expect(room.fake.opens, 1);
    room.mediaBuffering(false);
    room.disposeStream();
  });
  testWidgets('首次起播超时有备用线路时不等待虎牙重新签名接口', (tester) async {
    final gate = Completer<LivePlayUrl>();
    final source = _SlowHuya()..urlRequest = gate.future;
    final room = stalledRoom(source);
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 8));
    expect(room.currentLineIndex, 1);
    expect(room.fake.opens, 1);
    expect(source.calls, 0);
    gate.complete(LivePlayUrl(urls: ['https://unused/live.flv']));
    room.mediaBuffering(false);
    room.disposeStream();
  });
  testWidgets('缓冲恢复后不切换，后台不自动重连', (tester) async {
    final room = _Room();
    room.liveStatus.value = true;
    room.playUrls.add('https://first.example.com/live.flv');
    room.currentLineIndex = 0;
    room.mediaBuffering(true);
    room.mediaBuffering(false);
    await tester.pump(const Duration(seconds: 16));
    expect(room.fake.opens, 0);
    room.isBackground = true;
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 16));
    expect(room.fake.opens, 0);
    room.mediaBuffering(false);
  });
  testWidgets('健康播放的错误日志不重新打开视频', (tester) async {
    final room = _Room();
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.fake.state = const PlayerState(playing: true);
    room.mediaError('解码器暂时报告错误');
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 0);
  });
  testWidgets('同一次断流的多条错误和结束通知只切线一次', (tester) async {
    final room = _Room();
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.fake.state = const PlayerState(completed: true);
    room.mediaError('网络错误');
    await tester.pump();
    room.mediaError('流读取错误');
    await tester.pump();
    room.mediaEnd();
    await tester.pump();
    expect(room.fake.opens, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 1);
    room.disposeStream();
  });
  testWidgets('错误后恢复进度不打断当前连接', (tester) async {
    final room = _Room();
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;
    room.mediaError('短暂网络错误');
    await tester.pump();
    room.fake.state = const PlayerState(
        playing: true, buffering: true, position: Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 0);
    room.disposeStream();
  });
  testWidgets('重复缓冲通知不延长断流超时', (tester) async {
    final room = _Room();
    room.liveStatus.value = true;
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 10));
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 5));
    expect(room.fake.opens, 1);
    room.mediaBuffering(false);
    room.disposeStream();
  });
  testWidgets('缓冲时 playing 为 false 仍可恢复卡住的流', (tester) async {
    final room = _Room();
    room.liveStatus.value = true;
    room.fake.state = const PlayerState(buffering: true);
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.mediaBuffering(true);
    await tester.pump(const Duration(seconds: 15));
    expect(room.fake.opens, 1);
    room.mediaBuffering(false);
    room.disposeStream();
  });
  testWidgets('手动切线取消上一条流待处理的错误', (tester) async {
    final room = _Room();
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.mediaError('旧线路错误');
    room.changePlayLine(1);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 1);
    room.disposeStream();
  });
  testWidgets('旧流结束通知不关闭当前正常播放的直播', (tester) async {
    final room = _Room();
    room.liveStatus.value = true;
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;
    room.fake.state = const PlayerState(playing: true);
    room.mediaEnd();
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 0);
    expect(room.liveStatus.value, isTrue);
    room.disposeStream();
  });
  testWidgets('虎牙真正断流恢复时重新获取鉴权', (tester) async {
    final site = _Huya();
    final room =
        _Room(source: Site(id: 'huya', name: '', logo: '', liveSite: site));
    room.detail.value = LiveRoomDetail(
        roomId: '1',
        title: '',
        cover: '',
        userName: '',
        userAvatar: '',
        online: 0,
        status: true,
        url: '',
        data: '');
    room.qualites.add(LivePlayQuality(quality: '原画', data: {}));
    room.currentQuality = 0;
    room.currentLineIndex = 0;
    room.playUrls.addAll([
      'https://first/live.flv?token=old',
      'https://next/live.flv?token=old'
    ]);
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    expect(site.calls, 1);
    expect(room.playUrls.last, contains('token=new'));
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 1);
    room.disposeStream();
  });
  testWidgets('缓冲标志未清除但仍在播放时不切换线路', (tester) async {
    final room = stalledDouyin(_Douyin(), [
      'https://first/live.flv',
      'https://next/live.flv',
    ]);
    for (var i = 1; i <= 3; i++) {
      final position = Duration(seconds: i * 3);
      room.fake.state =
          PlayerState(playing: true, buffering: true, position: position);
      room.mediaBuffering(true);
      room.fake.state = PlayerState(
        playing: true,
        buffering: true,
        position: position + const Duration(milliseconds: 500),
      );
      await tester.pump(const Duration(seconds: 1));
      room.mediaBuffering(false);
    }
    expect(room.currentLineIndex, 0);
    expect(room.fake.opens, 0);
  });

  testWidgets('B站原画真彩反复短卡时切到现有备用线路并保留画质', (tester) async {
    final site = _Bili();
    final room = _Room(
      source: Site(id: 'bilibili', name: '', logo: '', liveSite: site),
    );
    room.detail.value = _liveDetail();
    room.liveStatus.value = true;
    room.qualites.add(LivePlayQuality(quality: '原画真彩', data: 10000));
    room.currentQuality = 0;
    room.currentQualityInfo.value = '原画真彩';
    room.currentLineIndex = 0;
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    await room.setPlayer();
    room.hasPlayed.value = true;

    for (var i = 0; i < 3; i++) {
      room.mediaBuffering(true);
      await tester.pump(const Duration(milliseconds: 200));
      room.mediaBuffering(false);
    }
    expect(room.currentLineIndex, 0);

    for (var i = 1; i <= 3; i++) {
      final position = Duration(seconds: i * 3);
      room.fake.state =
          PlayerState(playing: true, buffering: true, position: position);
      room.mediaBuffering(true);
      await tester.pump(const Duration(seconds: 1));
      if (i < 3) {
        expect(room.currentLineIndex, 0);
        room.fake.state = PlayerState(playing: true, position: position);
        room.mediaBuffering(false);
      }
    }
    final line = room.currentLineIndex;
    room.mediaBuffering(false);
    expect(line, 1);
    expect(room.currentQualityInfo.value, '原画真彩');
    expect(room.fake.opens, 2);
    expect(site.calls, 0);
    room.disposeStream();
  });

  testWidgets('B站断流时刷新过期播放地址', (tester) async {
    final site = _Bili();
    final room = _Room(
        source: Site(id: 'bilibili', name: '', logo: '', liveSite: site));
    room.detail.value = LiveRoomDetail(
        roomId: '1', title: '', cover: '', userName: '', userAvatar: '',
        online: 0, status: true, url: '', data: '');
    room.qualites.add(LivePlayQuality(quality: '原画', data: 10000));
    room.currentQuality = 0;
    room.currentLineIndex = 0;
    room.playUrls.addAll([
      'https://first/live.flv?token=old',
      'https://next/live.flv?token=old',
    ]);
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    expect(site.calls, 1);
    expect(room.playUrls.last, contains('token=new'));
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 1);
    room.disposeStream();
  });

  testWidgets('同档线路反复断流时保留原画，重连失败后提示', (tester) async {
    final source = _Bili();
    final room = _Room(
      source: Site(id: 'douyu', name: '', logo: '', liveSite: source),
    )..recoveryBackoffJitterMs = () => 0;
    room.detail.value = _liveDetail();
    room.liveStatus.value = true;
    room.qualites.addAll([
      LivePlayQuality(quality: '原画', data: 0),
      LivePlayQuality(quality: '超清', data: 1),
    ]);
    room.currentQuality = 0;
    room.currentLineIndex = 0;
    room.playUrls.add('https://first/live.flv');
    room.hasPlayed.value = true;

    const backoffWindows = [
      Duration.zero,
      Duration(milliseconds: 500),
      Duration(seconds: 1),
    ];
    for (var attempt = 0; attempt < 3; attempt++) {
      room.mediaError('断流');
      await tester.pump(const Duration(seconds: 3));
      if (backoffWindows[attempt] > Duration.zero) {
        await tester.pump(backoffWindows[attempt]);
      }
      room.hasPlayed.value = true;
    }

    expect(room.currentQuality, 0);
    expect(room.fake.opens, 2);
    expect(source.calls, 0);
    expect(room.errorMsg.value, '播放失败');
    room.disposeStream();
  });

  testWidgets('B站明示下发画质并在恢复后更新，保留手动档位', (tester) async {
    final site = _Bili()..actualQuality = '超清';
    final room = _Room(
      source: Site(id: 'bilibili', name: '', logo: '', liveSite: site),
    );
    room.detail.value = _liveDetail();
    room.qualites.add(LivePlayQuality(quality: '原画', data: 10000));
    room.selectManualQuality(0);
    await tester.pump();
    expect(room.currentQualityInfo.value, '原画（实播超清）');
    expect(room.currentQuality, 0);

    site.actualQuality = '原画';
    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    expect(site.calls, 2);
    expect(room.currentQualityInfo.value, '原画');
    expect(room.currentQuality, 0);
    room.disposeStream();
  });

  testWidgets('关闭直播间时即使开流队列阻塞也能超时释放播放器', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const toggleChannel =
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
    messenger.setMockMessageHandler(toggleChannel,
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        SystemChannels.platform, (_) async => null);
    addTearDown(() {
      messenger.setMockMessageHandler(toggleChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    final room = _Room();
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;
    final blocked = room.fake.opening = Completer<void>();
    unawaited(room.setPlayer());
    await tester.pump();
    expect(room.fake.opens, 1);

    room.onDelete();
    await tester.pump(const Duration(seconds: 2));
    for (var i = 0; i < 6 && room.fake.disposes == 0; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(room.fake.disposes, 1);
    if (!blocked.isCompleted) blocked.complete();
  });

  testWidgets('斗鱼断流恢复时调用 refreshPlaySign 更新签名与播放地址', (tester) async {
    final douyu = _Douyu();
    final room = _Room(
      source: Site(id: 'douyu', name: '斗鱼', logo: '', liveSite: douyu),
    );
    room.detail.value = _liveDetail(data: 'initial_sign');
    room.liveStatus.value = true;
    room.qualites.add(LivePlayQuality(quality: '原画', data: 0));
    room.currentQuality = 0;
    room.currentLineIndex = 0;
    room.playUrls.addAll([
      'https://first/live.flv?sign=initial_sign',
      'https://next/live.flv?sign=initial_sign',
    ]);
    room.hasPlayed.value = true;

    room.mediaError('断流');
    await tester.pump(const Duration(seconds: 3));
    expect(douyu.signRefreshes, 1);
    expect(douyu.urlCalls, 1);
    expect(room.detail.value?.data, 'refreshed_sign');
    expect(room.playUrls.first, contains('sign=refreshed_sign'));
    expect(room.fake.opens, 1);
    room.disposeStream();
  });

  testWidgets('后台听播会话断流可后台恢复，后台自动暂停流断流则在回前台立即恢复',
      (tester) async {
    final settings = Get.find<AppSettingsController>();
    final huyaSource = Site(id: 'huya', name: '虎牙', logo: '', liveSite: _Huya());
    // 1. 已开播且不自动暂停 -> 后台听播会话，允许后台断流恢复
    settings.playerAutoPause.value = false;
    final roomAudio = _Room(source: huyaSource);
    roomAudio.detail.value = _liveDetail();
    roomAudio.liveStatus.value = true;
    roomAudio.hasPlayed.value = true;
    roomAudio.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    roomAudio.currentLineIndex = 0;
    roomAudio.didChangeAppLifecycleState(AppLifecycleState.paused);
    roomAudio.mediaError('后台断流');
    await tester.pump(const Duration(seconds: 3));
    expect(roomAudio.fake.opens, 1);
    roomAudio.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();

    // 2. 开启后台自动暂停 -> 后台断流仅记录挂起恢复，返回前台后立即重连
    settings.playerAutoPause.value = true;
    final roomPaused = _Room(source: huyaSource);
    roomPaused.detail.value = _liveDetail();
    roomPaused.liveStatus.value = true;
    roomPaused.hasPlayed.value = true;
    roomPaused.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    roomPaused.currentLineIndex = 0;
    roomPaused.didChangeAppLifecycleState(AppLifecycleState.paused);
    roomPaused.mediaError('后台断流');
    await tester.pump(const Duration(seconds: 3));
    expect(roomPaused.fake.opens, 0);

    roomPaused.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(roomPaused.fake.opens, 1);
    roomAudio.disposeStream();
    roomPaused.disposeStream();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('进入后台固定暂停弹幕连接且不影响后台播放，回前台自动重连弹幕', (tester) async {
    final settings = Get.find<AppSettingsController>();
    settings.playerAutoPause.value = false;
    final tracker = _DanmakuTrackingHuya();
    final room = _AndroidRoom(
      source: Site(id: 'huya', name: '虎牙', logo: '', liveSite: tracker),
    );
    room.detail.value = _liveDetail()
        .copyWith(danmakuData: HuyaDanmakuArgs(ayyuid: 1, topSid: 1, subSid: 1));
    room.liveStatus.value = true;
    room.hasPlayed.value = true;
    room.playUrls.add('https://first/live.flv');
    room.currentLineIndex = 0;

    room.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump();
    expect(tracker.danmakuStops, 1);
    expect(room.fake.opens, 0);

    room.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(tracker.danmakuStarts, 1);
    room.disposeStream();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('起播未出进度时切后台再回前台自动恢复，长时间后台自动暂停后回前台自动重连',
      (tester) async {
    final settings = Get.find<AppSettingsController>();
    final source = Site(id: 'huya', name: '虎牙', logo: '', liveSite: _Huya());

    // 1. 起播阶段（hasPlayed == false）切后台，返回前台应立即恢复开流
    settings.playerAutoPause.value = false;
    final midStartup = _AndroidRoom(source: source);
    midStartup.detail.value = _liveDetail();
    midStartup.liveStatus.value = true;
    midStartup.hasPlayed.value = false;
    midStartup.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    midStartup.currentLineIndex = 0;
    midStartup.didChangeAppLifecycleState(AppLifecycleState.paused);
    midStartup.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(midStartup.fake.opens, 1);
    midStartup.disposeStream();

    // 2. 开启后台自动暂停且后台停留 >= 15s，返回前台自动重连避免旧长连接僵死
    var fakeNow = DateTime(2026, 12, 8, 22, 0);
    settings.playerAutoPause.value = true;
    final longPause = _AndroidRoom(source: source)
      ..qualityPolicyClock = () => fakeNow;
    longPause.detail.value = _liveDetail();
    longPause.liveStatus.value = true;
    longPause.hasPlayed.value = true;
    longPause.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    longPause.currentLineIndex = 0;
    longPause.fake.state = const PlayerState(playing: true, buffering: false);
    longPause.didChangeAppLifecycleState(AppLifecycleState.paused);
    fakeNow = fakeNow.add(const Duration(seconds: 20));
    longPause.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(longPause.fake.opens, 1);
    longPause.disposeStream();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Android 后台纯音频退回前台若 2.5s 内画面未恢复则自动触发重连，切房重置状态',
      (tester) async {
    final settings = Get.find<AppSettingsController>();
    settings.playerAutoPause.value = false;
    settings.backgroundAudioOnly.value = true;
    final source = Site(id: 'huya', name: '虎牙', logo: '', liveSite: _Huya());
    final room = _AndroidRoom(source: source);
    room.detail.value = _liveDetail();
    room.liveStatus.value = true;
    room.hasPlayed.value = true;
    room.playUrls.addAll(['https://first/live.flv', 'https://next/live.flv']);
    room.currentLineIndex = 0;
    room.fake.state = PlayerState(
      playing: true,
      buffering: false,
      track: Track(video: VideoTrack.no()),
    );

    room.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(room.isVideoTrackDisabled, isTrue);

    // 模拟重回前台后播放器保持播放态但视频轨尚未恢复（width == null & VideoTrack.no）
    room.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    expect(room.fake.opens, 0);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(room.fake.opens, 1);

    // 切房重置应清理视频轨禁用状态
    await room.setVideoTrackEnabled(false);
    expect(room.isVideoTrackDisabled, isTrue);
    room.resetRoom(Site(id: 'huya', name: '虎牙', logo: '', liveSite: _Huya()), '2');
    await tester.pump();
    expect(room.isVideoTrackDisabled, isFalse);
    room.disposeStream();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('断流重连和手动切线时保留已首帧渲染标记，避免封面或黑屏闪回', (tester) async {
    final source = _SlowHuya();
    final room = stalledRoom(source);
    room.firstFrameRendered.value = true;
    room.hasPlayed.value = true;

    room.changePlayLine(1);
    await tester.pump();
    expect(room.firstFrameRendered.value, isTrue);

    room.mediaError('网络断开');
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 2);
    expect(room.firstFrameRendered.value, isTrue);
    room.disposeStream();
  });

  testWidgets('非抖音平台起播无进展超时自动切换备线，且稳定播放10秒后重置重试计数', (tester) async {
    final source = _SlowHuya();
    final room = stalledRoom(source);
    room.mediaErrorRetryCount = 2;
    await room.setPlayer();
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 0);

    // 虎牙多线 10s 起播超时自动触发切换备线
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(room.fake.opens, 2);
    expect(room.currentLineIndex, 1);

    // 全平台在稳定播放 10s 后重置 mediaErrorRetryCount（不局限抖音）
    room.mediaErrorRetryCount = 2;
    room.fake.state = const PlayerState(playing: true);
    room.mediaPosition(const Duration(seconds: 2));
    room.mediaPosition(const Duration(seconds: 13));
    expect(room.mediaErrorRetryCount, 0);
    room.disposeStream();
  });

  testWidgets('Failed to open 致命错误触发自动重连切换备用线路', (tester) async {
    final room = stalledRoom(_SlowHuya());
    room.mediaError('Failed to open https://first/live.flv.');
    await tester.pump(const Duration(seconds: 3));
    expect(room.fake.opens, 1);
    expect(room.currentLineIndex, 1);
    room.disposeStream();
  });

  testWidgets('抖音已播放会话中备线失效时立即刷新房间重签新Token，不空耗剩余过期线路', (tester) async {
    final source = _Douyin();
    final room = stalledDouyin(source, [
      'https://expired/line0.flv',
      'https://expired/line1.flv',
      'https://expired/line2.flv',
      'https://expired/line3.flv',
    ])
      ..recoveryBackoffJitterMs = () => 0;
    // 模拟会话确实播放过（通过 mediaPosition 置位 _sessionHadPlayback）
    room.fake.state = const PlayerState(playing: true);
    room.mediaPosition(const Duration(seconds: 5));
    room.fake.state = const PlayerState(playing: true, buffering: true);

    // 第一次断流先切到备线 line1
    room.mediaError('断流1');
    await tester.pump(const Duration(seconds: 3));
    expect(room.currentLineIndex, 1);
    expect(source.refreshes, 0);

    // 备线1再度失效 -> 判定本组 Token 已失效，立即刷新房间而不是试 line2/line3
    room.mediaError('断流2');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 500));
    expect(source.refreshes, 1);
    expect(room.playUrls.first, contains('https://fresh/'));
    room.disposeStream();
  });

  testWidgets('LiveRoomPage 在 errorMsg 非空且未下播时展示错误提示与刷新重试按钮', (tester) async {
    final videoNotifier = ValueNotifier<PlatformVideoController?>(null);
    addTearDown(videoNotifier.dispose);
    final room = _UiErrorRoom(videoNotifier);
    Get.put<LiveRoomController>(room);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 450,
              child: Builder(
                builder: (_) => const LiveRoomPage().buildMediaPlayer(),
              ),
            ),
          ),
        ),
      );
      expect(find.text('刷新重试'), findsNothing);

      room.errorMsg.value = '网络连接不稳定，请检查网络后重试';
      await tester.pump();
      expect(find.text('网络连接不稳定，请检查网络后重试'), findsOneWidget);
      expect(find.text('刷新重试'), findsOneWidget);

      await tester.tap(find.text('刷新重试'));
      await tester.pump();
      expect(room.refreshCalls, 1);
    } finally {
      room.disposeStream();
      await room.fake.stream.playingEvents.close();
      await room.fake.stream.positionEvents.close();
    }
  });
}

class _FakeVideoController implements VideoController {
  _FakeVideoController(this.notifier, this.player);
  @override
  final ValueNotifier<PlatformVideoController?> notifier;
  @override
  final Player player;
  @override
  Future<void> get waitUntilFirstFrameRendered => Completer<void>().future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UiErrorRoom extends _Room {
  _UiErrorRoom(ValueNotifier<PlatformVideoController?> notifier) {
    fakeVideoController = _FakeVideoController(notifier, fake);
  }
  late final _FakeVideoController fakeVideoController;
  int refreshCalls = 0;
  @override
  VideoController get videoController => fakeVideoController;
  @override
  // ignore: must_call_super
  void onInit() {}
  @override
  // ignore: must_call_super
  void onClose() {}
  @override
  void refreshRoom() {
    refreshCalls++;
  }
}
