import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_pool.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';
import 'package:simple_live_app/services/danmaku_throttle.dart';
import 'package:simple_live_app/services/live_catchup_controller.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/playback_diagnostics.dart';
import 'package:simple_live_app/services/playback_route_history.dart';
import 'package:simple_live_app/services/startup_trace.dart';
import 'package:simple_live_app/services/stream_route_prober.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _FakeNative implements NativePlayer {
  final Map<String, String> properties = <String, String>{};
  int stops = 0;

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[property] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  @override
  final _FakeNative platform = _FakeNative();
  final List<String> opened = <String>[];
  final List<double> rates = <double>[];
  int stops = 0;
  int disposes = 0;

  @override
  PlayerState state = const PlayerState(playing: true, buffering: false);

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add((playable as Media).uri);
  }

  @override
  Future<void> setRate(double rate) async {
    rates.add(rate);
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> dispose() async {
    disposes++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDanmaku extends LiveDanmaku {
  @override
  int heartbeatTime = 10000;
  @override
  Future start(dynamic args) async {}
  @override
  Future stop() async {}
}

class _FakeDouyinSite extends DouyinSite {
  List<LivePlayQuality> nextQualities = <LivePlayQuality>[
    LivePlayQuality(
      quality: '原画',
      sort: 5,
      data: <String>[
        'https://cdn1.example/origin.flv',
        'https://cdn2.example/origin.flv',
        'https://cdn3.example/origin.flv',
      ],
    ),
    LivePlayQuality(
      quality: '超清',
      sort: 3,
      data: <String>[
        'https://cdn1.example/hd.flv',
        'https://cdn2.example/hd.flv',
      ],
    ),
    LivePlayQuality(
      quality: '高清',
      sort: 2,
      data: <String>['https://cdn1.example/sd.flv'],
    ),
  ];

  @override
  LiveDanmaku getDanmaku() => _FakeDanmaku();

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    return LiveRoomDetail(
      roomId: roomId,
      title: '抖音测试房',
      cover: 'https://img.example/cover.jpg',
      userName: '主播',
      userAvatar: '',
      online: 100,
      status: true,
      url: 'https://live.douyin.com/$roomId',
    );
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) async =>
      nextQualities;
}

class _MobileRoom extends LiveRoomController {
  _MobileRoom(Site site) : super(pSite: site, pRoomId: '610094830592');

  final fake = _FakePlayer();

  @override
  bool get isWindowsPlayback => false;

  @override
  bool get isAndroidPlayback => true;

  @override
  bool get isIosPlayback => false;

  @override
  bool get usesCellularQuality => true;

  @override
  Player get player => fake;

  @override
  Future<void> initializePlayer() async {
    final profile = buildPlayerProfile(phase: PlayerBufferPhase.startup);
    for (final entry in profile.toMpvProperties().entries) {
      await fake.platform.setProperty(entry.key, entry.value);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    StartupTraceRecorder.instance.clear();
  });

  tearDown(() async {
    StartupTraceRecorder.instance.clear();
    await PlayerPool.instance.resetForTest();
    Get.reset();
  });

  group('P0-2: firstFrame 缓冲档、1.2s 晋升与弱网提前回退', () {
    testWidgets('首帧前使用 512KB/1.5s 探测与 0.3s+no，首帧后 1.2s 升 startup，9s 升 steady',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final site = _FakeDouyinSite();
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      room.liveStatus.value = true;
      room.playUrls.assignAll(['https://cdn1.example/live.flv']);
      room.currentLineIndex = 0;

      await room.setPlayer();
      expect(room.fake.platform.properties['cache-pause-wait'], '0.3');
      expect(room.fake.platform.properties['cache-pause-initial'], 'no');
      expect(room.fake.platform.properties['demuxer-lavf-o'],
          PlayerProfile.baseDemuxerLavfO);
      expect(room.fake.platform.properties['demuxer-lavf-probesize'], '524288');
      expect(room.fake.platform.properties['demuxer-lavf-analyzeduration'], '1.5');

      room.mediaPosition(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 1100));
      expect(room.fake.platform.properties['cache-pause-wait'], '0.3');

      await tester.pump(const Duration(milliseconds: 100));
      expect(room.fake.platform.properties['cache-pause-wait'], '1.5');
      expect(room.fake.platform.properties['cache-pause-initial'], 'yes');
      expect(room.fake.platform.properties['demuxer-lavf-probesize'],
          PlayerProfile.defaultDemuxerLavfProbesize);
      expect(room.fake.platform.properties['demuxer-lavf-analyzeduration'], '0');

      await tester.pump(const Duration(seconds: 9));
      expect(room.fake.platform.properties['cache-pause-wait'], '1.0');
      room.disposeStream();
    });

    testWidgets('切备线与断流重连直接使用 startup 稳流参数，跳过 firstFrame 轻探针',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final site = _FakeDouyinSite();
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      room.liveStatus.value = true;
      room.playUrls.assignAll([
        'https://cdn1.example/live.flv',
        'https://cdn2.example/live.flv',
      ]);
      room.currentLineIndex = 1;

      await room.setPlayer(preserveLastFrame: true);
      expect(room.fake.platform.properties['cache-pause-wait'], '1.5');
      expect(room.fake.platform.properties['cache-pause-initial'], 'yes');
      expect(room.fake.platform.properties['demuxer-lavf-probesize'],
          PlayerProfile.defaultDemuxerLavfProbesize);
      expect(room.fake.platform.properties['demuxer-lavf-analyzeduration'], '0');
      room.disposeStream();
    });

    testWidgets('1.2s 内发生 underrun 立即回退 startup', (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final site = _FakeDouyinSite();
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      room.liveStatus.value = true;
      room.playUrls.assignAll(['https://cdn1.example/live.flv']);
      room.currentLineIndex = 0;

      await room.setPlayer();
      room.hasPlayed.value = true;
      room.mediaPosition(const Duration(milliseconds: 200));
      room.fake.state = const PlayerState(playing: true, buffering: true);
      room.mediaBuffering(true);
      await tester.pump();
      expect(room.fake.platform.properties['cache-pause-wait'], '1.5');
      expect(room.fake.platform.properties['cache-pause-initial'], 'yes');

      room.mediaBuffering(false);
      room.disposeStream();
    });
  });

  group('P1-1: 移动端掉帧保护与 5s 被动计数器采样', () {
    test('passiveDropProbeInterval 每 5s 采样丢帧计数器，平时零读取', () async {
      var now = DateTime(2026, 12, 5, 18, 0);
      var reads = 0;
      final diag = PlaybackDiagnostics(
        read: (key) async {
          reads++;
          return switch (key) {
            'container-fps' => '60',
            'frame-drop-count' => '4',
            'decoder-frame-drop-count' => '2',
            'hwdec-current' => 'mediacodec-copy',
            _ => '',
          };
        },
        readPassiveCacheSeconds: () => 2.5,
        passiveOnlyByDefault: true,
        passiveDropProbeInterval: const Duration(seconds: 5),
        now: () => now,
      );

      await diag.sample();
      expect(reads, 4);
      expect(diag.snapshot.value.voDrops, 4);
      expect(diag.snapshot.value.decoderDrops, 2);
      expect(diag.snapshot.value.hardwareDecoder, 'mediacodec-copy');

      // t=1s..4s 跳过读取
      now = now.add(const Duration(seconds: 3));
      await diag.sample();
      expect(reads, 4);
      expect(diag.snapshot.value.voDrops, isNull);

      // t=5s 再次采样
      now = now.add(const Duration(seconds: 2));
      await diag.sample();
      expect(reads, 8);
      expect(diag.snapshot.value.voDrops, 4);
      diag.dispose();
    });

    testWidgets('硬解掉帧先限流弹幕再提示，软解直接提示，均不自动降画质', (tester) async {
      await tester.pumpWidget(MaterialApp(
        navigatorObservers: [FlutterSmartDialog.observer],
        builder: FlutterSmartDialog.init(),
        home: const Scaffold(),
      ));
      Get.put<AppSettingsController>(_Settings());
      final site = _FakeDouyinSite();
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      room.detail.value = LiveRoomDetail(
        roomId: '610094830592',
        title: 't',
        cover: '',
        userName: 'u',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      room.qualites.assignAll(site.nextQualities);
      room.currentQuality = 0;
      room.liveStatus.value = true;
      room.hasPlayed.value = true;

      // 第一波连续 3 个 5s 窗口超 10% 掉帧（硬解生效中） -> 限流弹幕但不提示、不降画质
      for (final (sec, drops) in [(0, 0), (5, 45), (10, 90), (15, 135)]) {
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          voDrops: drops,
          decoderDrops: 0,
          hardwareDecoder: 'mediacodec-copy',
          cacheSeconds: 6,
          elapsed: Duration(seconds: sec),
        ));
      }
      expect(room.isMobileDropDanmakuHalved, isTrue);
      expect(room.hasShownMobileDropHint, isFalse);
      expect(room.currentQuality, 0);

      // 第二波仍掉帧 -> 温和 Toast 提示，仍保持原画质 0
      for (final (sec, drops) in [(20, 140), (25, 185), (30, 230), (35, 275)]) {
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          voDrops: drops,
          decoderDrops: 0,
          hardwareDecoder: 'mediacodec-copy',
          cacheSeconds: 6,
          elapsed: Duration(seconds: sec),
        ));
      }
      await tester.pump();
      expect(room.hasShownMobileDropHint, isTrue);
      expect(room.currentQuality, 0);

      // 软解（hwdec='no'）直接触发提示
      room.selectManualQuality(0);
      await tester.pump();
      room.hasPlayed.value = true;
      for (final (sec, drops) in [(40, 0), (45, 50), (50, 100), (55, 150)]) {
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          voDrops: drops,
          decoderDrops: 0,
          hardwareDecoder: 'no',
          cacheSeconds: 6,
          elapsed: Duration(seconds: sec),
        ));
      }
      await tester.pump();
      expect(room.hasShownMobileDropHint, isTrue);
      expect(room.currentQuality, 0);
      room.onClose();
      unawaited(SmartDialog.dismiss(status: SmartStatus.allToast));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 500));
    });
  });

  group('P1-2: 抖音 3s 影子探测换线与慢线惩罚', () {
    testWidgets('buffering 满 3s 且 cache < 1s 时探测备用线成功才切，带 10s 冷却与 150ms 过渡',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      var fakeNow = DateTime(2026, 12, 5, 18, 0);
      final probed = <String>[];
      var probeOk = true;
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: _FakeDouyinSite()),
      )
        ..qualityPolicyClock = (() => fakeNow)
        ..enableRouteProbe = true
        ..routeProber = StreamRouteProber(
          probeRequest: (uri, _, __) async {
            probed.add(uri.toString());
            return probeOk ? 200 : 503;
          },
        );
      addTearDown(room.disposeStream);
      room.detail.value = LiveRoomDetail(
        roomId: '1',
        title: 't',
        cover: 'https://img.example/c.jpg',
        userName: 'u',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      room.liveStatus.value = true;
      room.qualites.assignAll([
        LivePlayQuality(quality: '原画', sort: 5, data: const <String>[]),
      ]);
      room.currentQuality = 0;
      const line0 = 'https://cdn0.example/room.flv?t=1';
      const line1 = 'https://cdn1.example/room.flv?t=1';
      const line2 = 'https://cdn2.example/room.flv?t=1';
      room.playUrls.assignAll([line0, line1, line2]);
      room.currentLineIndex = 0;
      room.hasPlayed.value = true;
      room.firstFrameRendered.value = true;

      // 开始卡顿（cache=0.4s < 1.0s）
      room.playbackSample(const PlaybackSnapshot(
        sourceFps: 60,
        cacheSeconds: 0.4,
        elapsed: Duration(seconds: 2),
      ));
      room.fake.state = const PlayerState(playing: true, buffering: true);
      room.mediaBuffering(true);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();

      expect(probed, [line1]);
      expect(room.currentLineIndex, 1);
      expect(room.routeSwitchFading.value, isTrue);
      // 换线期间保留已出画标志，避免封面闪出
      expect(room.firstFrameRendered.value, isTrue);
      await tester.pump(const Duration(milliseconds: 160));
      expect(room.routeSwitchFading.value, isFalse);

      // 验证 PlaybackRouteHistory.slow 已记入惩罚：line0 即使曾快于 line1，惩罚后也会排后
      final history = PlaybackRouteHistory();
      history.success('douyin', '原画', line0, const Duration(milliseconds: 100));
      history.success('douyin', '原画', line1, const Duration(milliseconds: 200));
      expect(history.select('douyin', '原画', [line0, line1]), 0);
      history.slow('douyin', '原画', line0);
      expect(history.select('douyin', '原画', [line0, line1]), 1);

      // 10s 冷却期内不重复触发 3s 影子换线
      room.hasPlayed.value = true;
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      room.mediaBuffering(false);
      await tester.pump();
      room.mediaBuffering(true);
      await tester.pump(const Duration(seconds: 3));
      expect(probed.length, 1);
      expect(room.currentLineIndex, 1);

      // 冷却外但探测失败时不切线（留在 1，4s 看门狗再接管前为 1）
      room.mediaBuffering(false);
      fakeNow = fakeNow.add(const Duration(seconds: 11));
      probeOk = false;
      room.mediaBuffering(true);
      await tester.pump(const Duration(seconds: 3));
      expect(probed.length, 2);
      expect(room.currentLineIndex, 1);

      room.mediaBuffering(false);
      room.disposeStream();
    });
  });

  group('P1-3: 弹幕洪峰治理（批量入队 + 3s 动态限流）', () {
    testWidgets('onWSMessageBatch 合并批量写入且不递增 chatRenderRevision',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      Get.put<AppSettingsController>(_Settings());
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: _FakeDouyinSite()),
      );
      addTearDown(room.disposeStream);
      room.liveStatus.value = true;

      final beforeRev = room.chatRenderRevision.value;
      var notifyCount = 0;
      final sub = room.messages.listen((_) => notifyCount++);
      addTearDown(sub.cancel);

      final batch = List<LiveMessage>.generate(
        50,
        (i) => LiveMessage(
          type: LiveMessageType.chat,
          userName: 'user$i',
          message: 'msg-$i',
          color: LiveMessageColor.white,
        ),
      );
      room.onWSMessageBatch(batch);
      await tester.pump();

      expect(room.messages.length, 50);
      expect(notifyCount, 1);
      expect(room.chatRenderRevision.value, beforeRev);
    });

    test('DanmakuThrottle 滑动 3s 窗口按热度动态限流并叠加低端机倍率', () {
      var now = DateTime(2026, 12, 5, 18, 0);
      final throttle = DanmakuThrottle(
        maxPerSecond: 24,
        maxActiveOnScreen: 120,
        dynamicRate: true,
        now: () => now,
      );

      // 模拟 3 秒内涌入 150 条（rate = 50/s） -> base = clamp(50*0.6, 12, 32) = 30
      for (var i = 0; i < 150; i++) {
        now = now.add(const Duration(milliseconds: 20));
        throttle.allow(activeOnScreen: 10);
      }
      expect(throttle.effectiveMaxPerSecond, 30);

      // 叠加低端机倍率 0.6 -> 18/s，同屏上限 60，本人弹幕始终放行
      throttle.setTierLimits(rateMultiplier: 0.6, maxActiveOnScreen: 60);
      expect(throttle.effectiveMaxPerSecond, 18);
      expect(throttle.allow(activeOnScreen: 60), isFalse);
      expect(throttle.allow(activeOnScreen: 999, selfSend: true), isTrue);
    });
  });

  group('P1-5: 移动端默认最高性能配置与手选画质尊重', () {
    testWidgets('初始默认选中最高可用画质且允许 1.15x 追帧，手选画质仍以用户为准', (tester) async {
      final settings = Get.put<AppSettingsController>(_Settings())
        ..qualityLevel.value = 2
        ..liveCatchupEnable.value = true;
      final site = _FakeDouyinSite();
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      room.detail.value = LiveRoomDetail(
        roomId: '610094830592',
        title: 't',
        cover: '',
        userName: 'u',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      room.liveStatus.value = true;
      room.getPlayQualites(0);
      await tester.pump();

      expect(room.currentQuality, 0);
      expect(room.currentQualityInfo.value, '原画');

      // 移动端始终启用 1.08x -> 1.15x 追帧，不再因低配分级被抑制
      room.hasPlayed.value = true;
      room.fake.state = const PlayerState(
        playing: true,
        buffering: false,
        position: Duration(seconds: 10),
      );
      room.playbackSample(const PlaybackSnapshot(
        sourceFps: 60,
        cacheSeconds: 6,
        elapsed: Duration(seconds: 10),
      ));
      // 两次温和延迟采样（lag = 10s）进入 1.08x
      for (final (posSec, elapSec) in [(11, 21), (12, 22)]) {
        room.fake.state = PlayerState(
          playing: true,
          buffering: false,
          position: Duration(seconds: posSec),
        );
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          cacheSeconds: 12,
          elapsed: Duration(seconds: elapSec),
        ));
      }
      expect(room.fake.rates, contains(1.08));
      // 两次重度延迟采样（lag = 15s）升级至 1.15x
      for (final (posSec, elapSec) in [(13, 28), (14, 29)]) {
        room.fake.state = PlayerState(
          playing: true,
          buffering: false,
          position: Duration(seconds: posSec),
        );
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          cacheSeconds: 12,
          elapsed: Duration(seconds: elapSec),
        ));
      }
      expect(room.fake.rates, contains(1.15));

      // 用户手选超清 -> 尊重手选
      settings.preferNativeFrameRate.value = false;
      room.selectManualQuality(1);
      await tester.pump();
      expect(room.currentQuality, 1);
      expect(room.currentQualityInfo.value, '超清');
      room.disposeStream();
    });
  });

  group('P1-6: PlayerPool 单槽复用与状态清理', () {
    test('PlayerPool 默认复位彻底清理轨道、静音、请求头与首帧探测覆盖', () async {
      final fake = _FakePlayer();
      final entry = PooledPlayerEntry(
        player: fake,
        videoController: _UnusedVideoController(),
        configKey: 'mobile|64|auto',
      );
      final ok = await PlayerPool.defaultResetEntryForTest(entry);
      expect(ok, isTrue);
      expect(fake.stops, 1);
      expect(fake.rates, [1.0]);
      expect(fake.platform.properties['vid'], 'auto');
      expect(fake.platform.properties['aid'], 'auto');
      expect(fake.platform.properties['mute'], 'no');
      expect(fake.platform.properties['pause'], 'no');
      expect(fake.platform.properties['http-header-fields'], '');
      expect(fake.platform.properties['demuxer-lavf-o'],
          PlayerProfile.baseDemuxerLavfO);
      expect(fake.platform.properties['demuxer-lavf-probesize'],
          PlayerProfile.defaultDemuxerLavfProbesize);
      expect(fake.platform.properties['demuxer-lavf-analyzeduration'], '0');
      expect(fake.platform.properties['cache-pause-initial'], 'yes');
      expect(fake.platform.properties['cache-pause-wait'], '1.5');
    });
    test('连续进退房间 20 次仅创建 1 次，复用 19 次，配置变更与低内存自动淘汰',
        () async {
      var created = 0;
      var resets = 0;
      var disposes = 0;
      final pool = PlayerPool(
        resetEntry: (_) async {
          resets++;
          return true;
        },
        disposeEntry: (_) async {
          disposes++;
        },
      );

      for (var i = 0; i < 20; i++) {
        final acquired = pool.acquire(
          configKey: 'mobile|64|auto',
          create: () {
            created++;
            return PooledPlayerEntry(
              player: _FakePlayer(),
              videoController: _UnusedVideoController(),
              configKey: 'mobile|64|auto',
            );
          },
        );
        expect(acquired.reused, i > 0);
        await pool.release(acquired.entry);
      }

      expect(pool.totalCreated, 1);
      expect(pool.totalReused, 19);
      expect(created, 1);
      expect(resets, 20);
      expect(disposes, 0);
      expect(pool.hasStandby, isTrue);

      // 配置变更淘汰旧实例
      final next = pool.acquire(
        configKey: 'mobile|128|auto',
        create: () {
          created++;
          return PooledPlayerEntry(
            player: _FakePlayer(),
            videoController: _UnusedVideoController(),
            configKey: 'mobile|128|auto',
          );
        },
      );
      expect(next.reused, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(disposes, 1);

      await pool.release(next.entry);
      expect(pool.hasStandby, isTrue);
      await pool.clear();
      expect(pool.hasStandby, isFalse);
      expect(disposes, 2);
    });
  });

  group('P2-1: NetworkClass 网络分级与 weak/cellular 参数收敛', () {
    test('NetworkStatusService 依据 RTT 与传输类型切换 NetworkClass', () {
      final net = NetworkStatusService();
      net.handleResultsForTest([ConnectivityResult.wifi]);
      expect(net.networkClass.value, NetworkClass.wifi);

      net.handleResultsForTest([ConnectivityResult.mobile]);
      expect(net.networkClass.value, NetworkClass.cellular);

      net.recordProbeRtt(const Duration(milliseconds: 350));
      expect(net.networkClass.value, NetworkClass.weak);

      net.recordProbeRtt(const Duration(milliseconds: 120));
      expect(net.networkClass.value, NetworkClass.cellular);

      net.recordProbeFailure();
      expect(net.networkClass.value, NetworkClass.cellular);
      net.recordProbeFailure();
      expect(net.networkClass.value, NetworkClass.weak);

      net.handleResultsForTest([ConnectivityResult.wifi]);
      expect(net.networkClass.value, NetworkClass.wifi);
      net.onClose();
    });

    test('PlayerProfile 按 wifi/cellular/weak 应用对应缓存参数', () {
      const wifi = PlayerProfile(
        platform: PlayerPlatformKind.android,
        bufferMode: 0,
        phase: PlayerBufferPhase.steady,
        networkClass: NetworkClass.wifi,
      );
      const cell = PlayerProfile(
        platform: PlayerPlatformKind.android,
        bufferMode: 0,
        phase: PlayerBufferPhase.steady,
        networkClass: NetworkClass.cellular,
      );
      const weak = PlayerProfile(
        platform: PlayerPlatformKind.android,
        bufferMode: 0,
        phase: PlayerBufferPhase.steady,
        networkClass: NetworkClass.weak,
      );

      expect(wifi.cacheSecs, 15);
      expect(wifi.cachePauseWait, '1.0');
      expect(wifi.demuxerMaxBytes, 32 * 1024 * 1024);

      expect(cell.cacheSecs, 10);
      expect(cell.cachePauseWait, '1.2');
      expect(cell.demuxerMaxBytes, 16 * 1024 * 1024);

      expect(weak.cacheSecs, 8);
      expect(weak.cachePauseWait, '1.5');
      expect(weak.demuxerMaxBytes, 16 * 1024 * 1024);
    });

    testWidgets('弱网下抖音移动端保留全部备用线路并优先把异构协议提到第二条', (tester) async {
      Get.put<AppSettingsController>(_Settings())
        ..streamRouteProbeEnable.value = false
        ..qualityLevel.value = 2;
      final net = Get.put(NetworkStatusService());
      net.handleResultsForTest([ConnectivityResult.wifi]);
      net.recordProbeRtt(const Duration(milliseconds: 450));

      final site = _FakeDouyinSite()
        ..nextQualities = [
          LivePlayQuality(
            quality: '原画',
            sort: 5,
            data: <String>[
              'https://cdn1.example/a.flv',
              'https://cdn2.example/b.flv',
              'https://cdn3.example/c.m3u8',
            ],
          ),
        ];
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      room.detail.value = LiveRoomDetail(
        roomId: '610094830592',
        title: 't',
        cover: '',
        userName: 'u',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      room.liveStatus.value = true;
      room.qualites.assignAll(site.nextQualities);
      room.currentQuality = 0;

      room.getPlayUrl();
      await tester.pump();
      expect(room.playUrls.length, 3);
      expect(room.playUrls, [
        'https://cdn1.example/a.flv',
        'https://cdn3.example/c.m3u8',
        'https://cdn2.example/b.flv',
      ]);
      room.disposeStream();
    });
  });

  group('P2-2 & P2-3: 首帧封面占位与 StartupTrace 结构化诊断', () {
    testWidgets('firstFrameRendered 首帧前为 false，进展后翻为 true', (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final site = _FakeDouyinSite();
      final room = _MobileRoom(
        Site(id: 'douyin', name: '抖音', logo: '', liveSite: site),
      );
      addTearDown(room.disposeStream);
      room.liveStatus.value = true;
      room.playUrls.assignAll(['https://cdn1.example/live.flv']);
      room.currentLineIndex = 0;
      await room.setPlayer();
      expect(room.firstFrameRendered.value, isFalse);

      room.mediaPosition(const Duration(milliseconds: 120));
      expect(room.firstFrameRendered.value, isTrue);
      room.onClose();
      await tester.pump();
    });

    test('StartupTraceRecorder 常驻记录最近 20 条并支持 JSON 导出', () {
      var now = DateTime(2026, 12, 5, 18, 0);
      final recorder = StartupTraceRecorder(maxEntries: 20, now: () => now);
      for (var i = 0; i < 25; i++) {
        recorder.markRoomClick('douyin', '$i');
        now = now.add(const Duration(milliseconds: 50));
        final session = recorder.startAndTrackSession(
          siteId: 'douyin',
          roomId: '$i',
          networkClass: 'wifi',
          usedPlayerPool: i > 0,
        );
        session.setDetailMetadata(
          source: 'api',
          apiMs: 120,
          signMs: 18,
        );
        session.setHardwareDecoder('mediacodec');
        session.mark('detail');
        session.mark('open');
        session.mark('position');
        session.mark('firstFrame');
      }

      expect(recorder.records.length, 20);
      expect(recorder.records.first.roomId, '5');
      expect(recorder.latest?.roomId, '24');
      expect(recorder.latest?.hardwareDecoder, 'mediacodec');
      expect(recorder.latest?.detailApiMs, 120);
      expect(recorder.latest?.signMs, 18);

      final parsed = jsonDecode(recorder.exportJson()) as Map<String, dynamic>;
      expect(parsed['count'], 20);
      expect((parsed['traces'] as List).length, 20);
      expect((parsed['latest'] as Map)['detailSource'], 'api');
    });
  });

  group('P2-4: 追帧策略收敛（30s 上限 + 60s 冷却 + 低端机禁用 1.15x）', () {
    test('单次追帧最多持续 30s 后强制回 1.0x 并冷却 60s，低端机禁用 1.15x', () {
      var now = DateTime(2026, 12, 5, 18, 0);
      final catchup = LiveCatchupController(now: () => now);

      // 进入 1.08x -> 1.15x
      catchup.evaluate(15, enabled: true, buffering: false, active: true);
      expect(
        catchup.evaluate(15, enabled: true, buffering: false, active: true),
        1.15,
      );

      // 持续 29s 仍允许加速
      now = now.add(const Duration(seconds: 29));
      expect(
        catchup.evaluate(15, enabled: true, buffering: false, active: true),
        1.15,
      );

      // 达到 30s -> 强制降回 1.0x 并进入 60s 冷却
      now = now.add(const Duration(seconds: 1));
      expect(
        catchup.evaluate(15, enabled: true, buffering: false, active: true),
        1.0,
      );
      expect(catchup.isInCooldown, isTrue);

      // 冷却 59s 期间哪怕重开采样仍锁定 1.0x
      now = now.add(const Duration(seconds: 59));
      expect(
        catchup.evaluate(20, enabled: true, buffering: false, active: true),
        1.0,
      );

      // 超过 60s 后解除冷却，低端机 allowSevere=false 最高 1.08x
      now = now.add(const Duration(seconds: 2));
      expect(catchup.isInCooldown, isFalse);
      catchup.evaluate(
        20,
        enabled: true,
        buffering: false,
        active: true,
        allowSevere: false,
      );
      expect(
        catchup.evaluate(
          20,
          enabled: true,
          buffering: false,
          active: true,
          allowSevere: false,
        ),
        1.08,
      );
    });
  });
}

class _UnusedVideoController implements VideoController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
