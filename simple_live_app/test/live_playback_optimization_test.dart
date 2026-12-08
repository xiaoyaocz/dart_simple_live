import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/chat_message_widget_cache.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/playback_session.dart';
import 'package:simple_live_app/modules/live_room/player/player_pool.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';
import 'package:simple_live_app/modules/live_room/player/windows_video_quality.dart';
import 'package:simple_live_app/services/adaptive_quality_downgrade_policy.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/playback_diagnostics.dart';
import 'package:simple_live_app/services/windows_shader_assets.dart';
import 'package:simple_live_app/widgets/danmaku/base_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/canvas_danmaku.dart';
import 'package:simple_live_app/widgets/danmaku/scroll_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/utils/utils.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _TestSettings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _FakeNative implements NativePlayer {
  final Map<String, String> properties = <String, String>{};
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
  Future<void> stop() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDanmaku extends LiveDanmaku {
  int starts = 0;
  int stops = 0;

  @override
  int heartbeatTime = 60;

  @override
  Future start(dynamic args) async {
    starts++;
  }

  @override
  Future stop() async {
    stops++;
  }
}

class _TestSite extends HuyaSite {
  int getPlayUrlsCalls = 0;
  int getRoomDetailCalls = 0;
  final List<_FakeDanmaku> danmakuClients = <_FakeDanmaku>[];
  List<String> urls = <String>['https://cdn.example/live.flv'];

  @override
  LiveDanmaku getDanmaku() {
    final client = _FakeDanmaku();
    danmakuClients.add(client);
    return client;
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    getRoomDetailCalls++;
    return LiveRoomDetail(
      roomId: roomId,
      title: 'room',
      cover: '',
      userName: 'anchor',
      userAvatar: '',
      online: 1,
      status: true,
      url: '',
    );
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    getPlayUrlsCalls++;
    return LivePlayUrl(urls: urls);
  }
}

class _TestRoom extends LiveRoomController {
  _TestRoom(
    Site site, {
    bool windows = true,
    String initialCover = '',
  })  : _windows = windows,
        super(pSite: site, pRoomId: '100', pInitialCover: initialCover);

  final bool _windows;
  final _FakePlayer fake = _FakePlayer();
  bool _initialized = false;

  @override
  bool get hasInitializedPlayer => _initialized;

  @override
  bool get isWindowsPlayback => _windows;

  @override
  bool get isAndroidPlayback => !_windows;

  @override
  bool get isIosPlayback => false;

  @override
  Player get player => fake;

  @override
  Future<void> initializePlayer() async {
    _initialized = true;
    final profile = buildPlayerProfile(phase: PlayerBufferPhase.startup);
    for (final entry in profile.toMpvProperties().entries) {
      await fake.platform.setProperty(entry.key, entry.value);
    }
    if (isWindowsPlayback) {
      await WindowsVideoQuality.applyProfileDecision(
        fake.platform,
        WindowsVideoQuality.decideVideoProfile(
          sourceWidth: fake.state.width ?? 0,
          sourceHeight: fake.state.height ?? 0,
          outputWidth: 0,
          outputHeight: 0,
          superResolutionPreference:
              AppSettingsController.instance.windowsSuperResolution.value,
          dropDegraded: isWindowsQualityDegraded,
        ),
        shaderPath: WindowsShaderAssets.resolveFsrcnnxPath(),
      );
    }
  }
}

LiveRoomDetail _roomDetail() => LiveRoomDetail(
      roomId: '100',
      title: 'room',
      cover: '',
      userName: 'anchor',
      userAvatar: '',
      online: 100,
      status: true,
      url: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P2-1 / P0-2 / P1-4: 统一 PlayerProfile、双档缓冲与 HLS 边沿对齐', () {
    test('PlayerProfile 完整矩阵校验且 cache-pause-wait 永不低于 0.3s', () {
      for (final platform in PlayerPlatformKind.values) {
        for (final mode in [0, 1, 2]) {
          for (final phase in PlayerBufferPhase.values) {
            for (final multiView in [false, true]) {
              for (final isHls in [false, true]) {
                final profile = PlayerProfile(
                  platform: platform,
                  bufferMode: mode,
                  phase: phase,
                  isMultiView: multiView,
                  isHls: isHls,
                  bufferSizeMb: multiView ? 16 : null,
                );
                final props = profile.toMpvProperties();
                expect(double.parse(props['cache-pause-wait']!),
                    greaterThanOrEqualTo(0.3));
                expect(props['demuxer-max-back-bytes'], '0');
                expect(
                  props['demuxer-lavf-o'],
                  PlayerProfile.demuxerLavfO(
                    isHls: isHls,
                    fastStart: phase == PlayerBufferPhase.firstFrame,
                  ),
                );
                expect(
                  props['cache-pause-initial'],
                  mode == 0 && phase == PlayerBufferPhase.firstFrame
                      ? 'no'
                      : 'yes',
                );
                expect(int.parse(props['demuxer-max-bytes']!),
                    lessThanOrEqualTo(profile.bufferSizeBytes));
              }
            }
          }
        }
      }

      // 均衡起播与稳态精确阈值校验
      expect(
        const PlayerProfile(
          platform: PlayerPlatformKind.windows,
          bufferMode: 0,
          phase: PlayerBufferPhase.startup,
        ).cachePauseWait,
        '1.0',
      );
      expect(
        const PlayerProfile(
          platform: PlayerPlatformKind.windows,
          bufferMode: 0,
          phase: PlayerBufferPhase.steady,
        ).cachePauseWait,
        '0.8',
      );
      expect(
        const PlayerProfile(
          platform: PlayerPlatformKind.android,
          bufferMode: 0,
          phase: PlayerBufferPhase.startup,
        ).cachePauseWait,
        '1.5',
      );
      expect(
        const PlayerProfile(
          platform: PlayerPlatformKind.ios,
          bufferMode: 0,
          phase: PlayerBufferPhase.steady,
        ).cachePauseWait,
        '1.0',
      );
      expect(
        const PlayerProfile(
          platform: PlayerPlatformKind.ios,
          bufferMode: 2,
        ).cachePauseWait,
        '0.5',
      );
      expect(
        const PlayerProfile(
          platform: PlayerPlatformKind.android,
          bufferMode: 2,
        ).cachePauseWait,
        '0.3',
      );

      expect(PlayerProfile.isHlsUrl('https://cdn.example/live/room.m3u8?tx=1'),
          isTrue);
      expect(PlayerProfile.isHlsUrl('https://cdn.example/live/room.M3U8'),
          isTrue);
      expect(PlayerProfile.isHlsUrl('https://cdn.example/live/room.flv?tx=1'),
          isFalse);
    });

    testWidgets('HLS/FLV 切换对齐 demuxer-lavf-o，首帧后 9s 从起播平滑降至稳态缓冲门槛',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      addTearDown(Get.reset);
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite()),
        windows: false,
      );
      room.liveStatus.value = true;
      room.playUrls.assignAll([
        'https://hls.example/stream.m3u8?token=abc',
        'https://flv.example/stream.flv?token=abc',
      ]);
      room.currentLineIndex = 0;
      await room.setPlayer();
      expect(room.fake.platform.properties['demuxer-lavf-o'],
          '${PlayerProfile.baseDemuxerLavfO},live_start_index=-2');
      expect(room.fake.platform.properties['demuxer-lavf-probesize'], '65536');
      expect(room.fake.platform.properties['demuxer-lavf-analyzeduration'], '0.5');
      expect(room.fake.platform.properties['cache-pause-wait'], '0.3');
      expect(room.fake.platform.properties['cache-pause-initial'], 'no');

      room.mediaPosition(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(room.fake.platform.properties['cache-pause-wait'], '1.5');
      expect(room.fake.platform.properties['cache-pause-initial'], 'yes');
      expect(room.fake.platform.properties['demuxer-lavf-probesize'], '0');
      expect(room.fake.platform.properties['demuxer-lavf-analyzeduration'], '0');

      await tester.pump(const Duration(seconds: 8));
      expect(room.fake.platform.properties['cache-pause-wait'], '1.5');
      await tester.pump(const Duration(seconds: 1));
      expect(room.fake.platform.properties['cache-pause-wait'], '1.0');

      room.changePlayLine(1);
      await tester.pump();
      expect(room.fake.platform.properties['demuxer-lavf-o'],
          PlayerProfile.baseDemuxerLavfO);
      expect(room.fake.platform.properties['demuxer-lavf-probesize'], '65536');
      expect(room.fake.platform.properties['demuxer-lavf-analyzeduration'], '0.5');
      expect(room.fake.platform.properties['cache-pause-wait'], '0.3');
      expect(room.fake.platform.properties['cache-pause-initial'], 'no');

      room.disposeStream();
    });
  });

  group('P0-1: 断网重试治理与指数退避', () {
    test('PlaybackSession 退避序列为 0 -> 0.5s -> 1s -> 2s (+0..300ms 抖动)', () {
      final session = PlaybackSession();
      expect(session.nextBackoffDelay(0, jitterMs: 123), Duration.zero);
      expect(session.nextBackoffDelay(1, jitterMs: 150),
          const Duration(milliseconds: 650));
      expect(session.nextBackoffDelay(2, jitterMs: 200),
          const Duration(milliseconds: 1200));
      expect(session.nextBackoffDelay(3, jitterMs: 300),
          const Duration(milliseconds: 2300));
      expect(session.nextBackoffDelay(4, jitterMs: 50),
          const Duration(milliseconds: 2050));
    });

    testWidgets('lost 停定时器并提示断网且阻止重连；reconnected 复位后单次重连；连续5次失败停止重试',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      WindowsShaderAssets.testOverrideResolver = () => 'C:/shaders/FSRCNNX.glsl';
      addTearDown(() {
        WindowsShaderAssets.testOverrideResolver = null;
        Get.reset();
      });
      final testSite = _TestSite();
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: testSite),
      );
      room.recoveryBackoffJitterMs = () => 100;
      room.detail.value = _roomDetail();
      room.liveStatus.value = true;
      room.playUrls.assignAll(['https://cdn.example/live.flv']);
      room.currentLineIndex = 0;

      // 断网：取消看门狗、保留最后一帧、加聊天提示、拦截重连
      room.mediaBuffering(true);
      room.handleNetworkTransitionForTest(NetworkTransition.lost);
      expect(room.waitingForNetwork, isTrue);
      expect(room.messages.last.message, '网络已断开');
      await tester.pump(const Duration(seconds: 16));
      room.mediaError('断网错误');
      await tester.pump(const Duration(seconds: 4));
      expect(room.fake.opened, isEmpty);
      expect(testSite.getPlayUrlsCalls, 0);

      // 恢复网络：清空等待态并触发单次恢复
      room.fake.state = const PlayerState(playing: false, buffering: true);
      room.handleNetworkTransitionForTest(NetworkTransition.reconnected);
      await tester.pump();
      await tester.pump();
      expect(room.waitingForNetwork, isFalse);
      expect(room.fake.opened.length, 1);

      // 模拟恢复成功后清除计数
      room.fake.state = const PlayerState(playing: true, buffering: false);
      room.mediaPosition(const Duration(seconds: 2));
      expect(room.consecutiveRecoveryFailures, 0);

      // 连续失败 5 次（attempt 1 立即，attempt 2..5 按 0.5/1/2/2 + 100ms 退避），第 6 次暂停
      room.fake.state = const PlayerState(playing: false, completed: true);
      room.mediaError('fail-1');
      await tester.pump(const Duration(seconds: 3));
      expect(room.consecutiveRecoveryFailures, 1);

      room.mediaError('fail-2');
      await tester.pump(const Duration(seconds: 3));
      expect(room.consecutiveRecoveryFailures, 1);
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.consecutiveRecoveryFailures, 2);

      room.mediaError('fail-3');
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 1100));
      expect(room.consecutiveRecoveryFailures, 3);

      room.mediaError('fail-4');
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 2100));
      expect(room.consecutiveRecoveryFailures, 4);

      room.mediaError('fail-5');
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 2100));
      expect(room.consecutiveRecoveryFailures, 5);

      room.mediaError('fail-6');
      await tester.pump(const Duration(seconds: 3));
      expect(room.recoveryRetryExhausted, isTrue);
      final opensBeforeExhausted = room.fake.opened.length;
      room.mediaError('fail-7');
      await tester.pump(const Duration(seconds: 5));
      expect(room.fake.opened.length, opensBeforeExhausted);

      room.disposeStream();
    });
  });

  group('P0-3 / P1-1: 弹幕异步光栅化与 60Hz 限频', () {
    testWidgets('paintImg 在 image == null 时安全跳过不抛异常且释放迟到图像', (tester) async {
      final item = DanmakuItem<dynamic>(
        content: DanmakuContentItem('pending'),
        width: 80,
        height: 24,
        image: null,
      );
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      expect(
        () => BaseDanmakuPainter.paintImg(canvas, item, 10, 10, 1.0),
        returnsNormally,
      );
      rec.endRecording().dispose();

      // 也验证 ScrollDanmakuPainter 绘制 null image 的 DanmakuItem 不抛异常且推进位置
      final painter = ScrollDanmakuPainter(
        length: 1,
        danmakuItems: [item..xPosition = 200],
        durationInMilliseconds: 10000,
        fontSize: 16,
        fontWeight: 4,
        strokeWidth: 2,
        devicePixelRatio: 1.0,
        running: true,
        tick: 1000,
      );
      final rec2 = ui.PictureRecorder();
      painter.paint(Canvas(rec2), const Size(400, 200));
      rec2.endRecording().dispose();
      expect(item.drawTick, 1000);

      // 销毁后迟到 attachImage 自动释放新图像
      final p = DmUtils.generateParagraph(
        content: item.content,
        fontSize: 16,
        fontWeight: 4,
      );
      final pic = DmUtils.recordDanmakuPicture(
        contentParagraph: p,
        content: item.content,
        fontSize: 16,
        fontWeight: 4,
        strokeWidth: 2,
        devicePixelRatio: 1.0,
      );
      p.dispose();
      final img = await tester.runAsync(() => DmUtils.rasterizePictureAsync(pic));
      item.dispose();
      item.attachImage(img!);
      expect(item.image, isNull);
    });

    testWidgets('120Hz VSync (每 8ms 一帧) 下弹幕画布仅按 >= 16ms (~60Hz) 发布重绘刻',
        (tester) async {
      late DanmakuController controller;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 500,
              height: 240,
              child: DanmakuScreen(
                createdController: (c) => controller = c,
                option: const DanmakuOption(safeArea: false, duration: 10),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      controller.addDanmaku(DanmakuContentItem('fps-cap', selfSend: true));
      await tester.pump();
      // 先推进 16ms 让首帧 tick 完成注册（drawTick=16）
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.scrollDanmaku.single.drawTick, 16);
      final tick16X = controller.scrollDanmaku.single.xPosition;

      // 下一次 8ms tick（24ms - 16ms = 8ms < 16ms）：被 60Hz 限频跳过
      await tester.pump(const Duration(milliseconds: 8));
      expect(controller.scrollDanmaku.single.drawTick, 16);
      expect(controller.scrollDanmaku.single.xPosition, tick16X);

      // 再过 8ms（32ms - 16ms = 16ms >= 16ms）：放行重绘并推进位置
      await tester.pump(const Duration(milliseconds: 8));
      expect(controller.scrollDanmaku.single.drawTick, 32);
      expect(controller.scrollDanmaku.single.xPosition, lessThan(tick16X));

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('P1-2: 聊天项缓存', () {
    test('相同签名命中同一 Widget 实例，样式/修订签名变化后失效重建', () {
      final cache = ChatMessageWidgetCache(maxEntries: 2);
      final m1 = LiveMessage(
        type: LiveMessageType.chat,
        userName: 'u1',
        message: 'hello',
        color: LiveMessageColor.white,
      );
      final m2 = LiveMessage(
        type: LiveMessageType.chat,
        userName: 'u2',
        message: 'world',
        color: LiveMessageColor.white,
      );
      final m3 = LiveMessage(
        type: LiveMessageType.chat,
        userName: 'u3',
        message: 'evict',
        color: LiveMessageColor.white,
      );
      var builds = 0;

      cache.syncSignature((false, true, 14.0, false, 0));
      final w1 = cache.getOrBuild(m1, () {
        builds++;
        return const Text('m1');
      });
      final w1Again = cache.getOrBuild(m1, () {
        builds++;
        return const Text('m1-new');
      });
      expect(identical(w1, w1Again), isTrue);
      expect(builds, 1);
      expect(cache.hitCount, 1);

      cache.getOrBuild(m2, () {
        builds++;
        return const Text('m2');
      });
      cache.getOrBuild(m3, () {
        builds++;
        return const Text('m3');
      });
      expect(cache.length, 2);

      // 签名变化清空缓存
      cache.syncSignature((false, true, 16.0, false, 0));
      expect(cache.length, 0);
      final w3Rebuilt = cache.getOrBuild(m3, () {
        builds++;
        return const Text('m3-16');
      });
      expect(identical(w3Rebuilt, w1), isFalse);
    });
  });

  group('P1-3: Windows 超分与缩放决策 + PlaybackDropGuard', () {
    test('decideVideoProfile 在同分辨率关闭超分、>=1440p 降级 spline36、丢帧后降级', () {
      final native1080 = WindowsVideoQuality.decideVideoProfile(
        sourceWidth: 1920,
        sourceHeight: 1080,
        outputWidth: 1920,
        outputHeight: 1080,
        superResolutionPreference: true,
      );
      expect(native1080.enableSuperResolution, isFalse);
      expect(native1080.scaleFilter, 'ewa_lanczossharp');
      expect(native1080.enableDeband, isTrue);

      final upscaleTo2k = WindowsVideoQuality.decideVideoProfile(
        sourceWidth: 1920,
        sourceHeight: 1080,
        outputWidth: 2560,
        outputHeight: 1440,
        superResolutionPreference: true,
      );
      expect(upscaleTo2k.enableSuperResolution, isTrue);
      expect(upscaleTo2k.scaleFilter, 'spline36');
      expect(upscaleTo2k.enableDeband, isTrue);

      final native2k = WindowsVideoQuality.decideVideoProfile(
        sourceWidth: 2560,
        sourceHeight: 1440,
        outputWidth: 2560,
        outputHeight: 1440,
        superResolutionPreference: true,
      );
      expect(native2k.enableSuperResolution, isFalse);
      expect(native2k.scaleFilter, 'spline36');

      final degraded = WindowsVideoQuality.decideVideoProfile(
        sourceWidth: 1280,
        sourceHeight: 720,
        outputWidth: 1920,
        outputHeight: 1080,
        superResolutionPreference: true,
        dropDegraded: true,
      );
      expect(degraded.enableSuperResolution, isFalse);
      expect(degraded.enableDeband, isFalse);
    });

    testWidgets('Windows 连续 3 个 5s 窗口丢帧 >10% 临时关闭超分与去色带，30s 后重试恢复',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      WindowsShaderAssets.testOverrideResolver = () => 'C:/shaders/FSRCNNX.glsl';
      addTearDown(() {
        WindowsShaderAssets.testOverrideResolver = null;
        Get.reset();
      });
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite()),
        windows: true,
      );
      await room.initializePlayer();
      expect(
          room.fake.platform.properties['glsl-shaders'], 'C:/shaders/FSRCNNX.glsl');
      room.detail.value = _roomDetail();
      room.liveStatus.value = true;
      room.hasPlayed.value = true;
      room.fake.state = const PlayerState(
        playing: true,
        buffering: false,
        width: 1280,
        height: 720,
      );

      for (final (sec, drops) in [(0, 0), (5, 40), (10, 80), (15, 120)]) {
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          voDrops: drops,
          decoderDrops: 0,
          cacheSeconds: 8.0,
          elapsed: Duration(seconds: sec),
        ));
      }
      await tester.pump();
      expect(room.isWindowsQualityDegraded, isTrue);
      expect(room.fake.platform.properties['glsl-shaders'], '');
      expect(room.fake.platform.properties['deband'], 'no');

      await tester.pump(const Duration(seconds: 30));
      expect(room.isWindowsQualityDegraded, isFalse);
      expect(
          room.fake.platform.properties['glsl-shaders'], 'C:/shaders/FSRCNNX.glsl');
      expect(room.fake.platform.properties['deband'], 'yes');

      room.disposeStream();
    });
  });

  group('P2-2: 可选弱网自动降档（默认关闭）', () {
    test('AdaptiveQualityDowngradePolicy 默认关闭不触发；开启后按冷却与回升策略工作', () {
      final policy = AdaptiveQualityDowngradePolicy();
      var now = DateTime(2026, 12, 5, 12, 0);
      policy.recordRebuffer(const Duration(seconds: 3), now);
      policy.recordCacheSample(0.8, now.add(const Duration(seconds: 5)));
      policy.recordRebuffer(
          const Duration(seconds: 4), now.add(const Duration(seconds: 10)));

      // 关闭时不降档
      final disabledDecision = policy.evaluate(
        enabled: false,
        currentIndex: 0,
        availableQualities: const [true, true, true],
        now: now.add(const Duration(seconds: 10)),
      );
      expect(disabledDecision.action, AdaptiveQualityAction.none);

      // 开启后仅降 1 档且跳过不可用档位
      final down1 = policy.evaluate(
        enabled: true,
        currentIndex: 0,
        availableQualities: const [true, false, true, true],
        now: now.add(const Duration(seconds: 11)),
      );
      expect(down1.action, AdaptiveQualityAction.downgrade);
      expect(down1.targetIndex, 2);
      expect(down1.originalIndex, 0);

      // 10 分钟冷却期内不连续降档
      now = now.add(const Duration(minutes: 2));
      policy.recordRebuffer(const Duration(seconds: 3), now);
      policy.recordCacheSample(0.9, now.add(const Duration(seconds: 2)));
      policy.recordRebuffer(
          const Duration(seconds: 3), now.add(const Duration(seconds: 5)));
      final blocked = policy.evaluate(
        enabled: true,
        currentIndex: 2,
        availableQualities: const [true, false, true, true],
        now: now.add(const Duration(seconds: 6)),
      );
      expect(blocked.action, AdaptiveQualityAction.none);

      // 连续 3 分钟无再缓冲且 cache > 4s 回升至原画质
      policy.recordCacheSample(5.2, now.add(const Duration(seconds: 10)));
      final tooEarly = policy.evaluate(
        enabled: true,
        currentIndex: 2,
        availableQualities: const [true, false, true, true],
        now: now.add(const Duration(minutes: 2, seconds: 59)),
      );
      expect(tooEarly.action, AdaptiveQualityAction.none);

      final up = policy.evaluate(
        enabled: true,
        currentIndex: 2,
        availableQualities: const [true, false, true, true],
        now: now.add(const Duration(minutes: 3, seconds: 11)),
      );
      expect(up.action, AdaptiveQualityAction.upgrade);
      expect(up.targetIndex, 0);
    });

    testWidgets('LiveRoomController 触发弱网降档并支持“恢复原画质”', (tester) async {
      final settings = Get.put<AppSettingsController>(_TestSettings());
      addTearDown(Get.reset);
      settings.weakNetworkAutoDowngrade.value = true;
      var fakeNow = DateTime(2026, 12, 5, 18, 0);
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite()),
        windows: false,
      )..qualityPolicyClock = () => fakeNow;
      room.detail.value = _roomDetail();
      room.liveStatus.value = true;
      room.hasPlayed.value = true;
      room.qualites.assignAll([
        LivePlayQuality(quality: '原画', sort: 2, data: 'a'),
        LivePlayQuality(quality: '超清', sort: 1, data: 'b'),
      ]);
      room.currentQuality = 0;
      room.currentLineIndex = 0;
      room.playUrls.assignAll(['https://cdn.example/live.flv']);

      room.playbackSample(const PlaybackSnapshot(
        sourceFps: 60,
        voDrops: 0,
        decoderDrops: 0,
        cacheSeconds: 0.9,
        elapsed: Duration(seconds: 1),
      ));
      for (var i = 0; i < 2; i++) {
        room.fake.state = PlayerState(
          playing: true,
          buffering: true,
          position: Duration(seconds: i + 1),
        );
        room.mediaBuffering(true);
        fakeNow = fakeNow.add(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 3));
        room.fake.state = PlayerState(
          playing: true,
          buffering: false,
          position: Duration(seconds: i + 2),
        );
        room.mediaBuffering(false);
        fakeNow = fakeNow.add(const Duration(seconds: 2));
      }
      await tester.pump();
      expect(room.currentQuality, 1);
      expect(room.canRestoreOriginalQuality, isTrue);
      expect(room.messages.last.message, contains('弱网波动，已自动降至「超清」'));
      expect((room.messages.last.data as Map)['action'], 'restore_quality');

      room.restoreOriginalQuality();
      await tester.pump();
      expect(room.currentQuality, 0);
      expect(room.canRestoreOriginalQuality, isFalse);

      room.disposeStream();
    });

    testWidgets('Windows 连续两次触发掉帧降档后锁定，手动恢复后解锁并恢复高画质参数',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      WindowsShaderAssets.testOverrideResolver = () => 'C:/shaders/FSRCNNX.glsl';
      addTearDown(() {
        WindowsShaderAssets.testOverrideResolver = null;
        Get.reset();
      });
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite()),
        windows: true,
      );
      await room.initializePlayer();
      room.detail.value = _roomDetail();
      room.liveStatus.value = true;
      room.hasPlayed.value = true;
      room.fake.state = const PlayerState(
        playing: true,
        buffering: false,
        width: 1280,
        height: 720,
      );

      // 第一次触发
      room.triggerWindowsDropDegradation();
      await tester.pump();
      expect(room.isWindowsQualityDegraded, isTrue);
      expect(room.isWindowsQualityDegradeLocked, isFalse);
      expect(room.fake.platform.properties['hdr-compute-peak'], 'no');

      // 30s 自动恢复重试
      await tester.pump(const Duration(seconds: 30));
      expect(room.isWindowsQualityDegraded, isFalse);

      // 第二次触发 -> 锁定不再 30s 重试
      room.triggerWindowsDropDegradation();
      await tester.pump();
      expect(room.isWindowsQualityDegraded, isTrue);
      expect(room.isWindowsQualityDegradeLocked, isTrue);
      await tester.pump(const Duration(seconds: 35));
      expect(room.isWindowsQualityDegraded, isTrue);
      expect(room.isWindowsQualityDegradeLocked, isTrue);

      // 手动刷新/换清晰度重置解锁
      room.resetWindowsDropDegradation();
      await tester.pump();
      expect(room.isWindowsQualityDegraded, isFalse);
      expect(room.isWindowsQualityDegradeLocked, isFalse);
      room.disposeStream();
    });

    testWidgets('PlaybackSnapshot.hasDropCounters 为 false 时不触发移动端掉帧降档或限流',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      addTearDown(Get.reset);
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite()),
        windows: false,
      );
      room.detail.value = _roomDetail();
      room.liveStatus.value = true;
      room.hasPlayed.value = true;

      for (final sec in [0, 5, 10, 15]) {
        room.playbackSample(PlaybackSnapshot(
          sourceFps: 60,
          voDrops: sec * 20,
          decoderDrops: sec * 20,
          hasDropCounters: false,
          elapsed: Duration(seconds: sec),
        ));
      }
      await tester.pump();
      expect(room.isMobileDropDanmakuHalved, isFalse);
      expect(room.hasShownMobileDropHint, isFalse);
      room.disposeStream();
    });

    testWidgets('关闭弹幕开关后 onWSMessageBatch 保留聊天消息但跳过弹幕绘制',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      addTearDown(Get.reset);
      final room = _TestRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite()),
        windows: false,
      );
      room.detail.value = _roomDetail();
      room.liveStatus.value = true;
      room.showDanmakuState.value = false;

      var added = 0;
      room.danmakuController = DanmakuController(
        addDanmaku: (_) => added++,
        updateOption: (_) {},
        pause: () {},
        resume: () {},
        clear: () {},
        resync: () {},
        getOption: () => DanmakuOption(),
        isRunning: () => true,
        findDanmaku: (_) => const Iterable.empty(),
        findSingleDanmaku: (_) => null,
        getViewWidth: () => 500,
        getViewHeight: () => 240,
        getInFlightRasterCount: () => 0,
        getPendingQueueLength: () => 0,
        getOverBudgetFrameCount: () => 0,
        scrollDanmaku: const [],
        staticDanmaku: const [],
        specialDanmaku: const [],
      );

      room.onWSMessageBatch([
        LiveMessage(
          type: LiveMessageType.chat,
          userName: 'viewer',
          message: 'hello',
          color: LiveMessageColor.white,
        ),
      ]);
      expect(room.messages.length, 1);
      expect(added, 0);
      room.disposeStream();
    });

    test('PlayerPool buildConfigKey 区分 audioOutput 且 clear() 能拦截并发归还竞态',
        () async {
      final k1 = PlayerPool.buildConfigKey(
        bufferSizeMb: 64,
        logLevel: MPVLogLevel.error,
        custom: false,
        compatibility: false,
        hardwareDecode: true,
        videoOutput: 'gpu',
        hardwareDecoder: 'auto',
        audioOutput: 'auto',
      );
      final k2 = PlayerPool.buildConfigKey(
        bufferSizeMb: 64,
        logLevel: MPVLogLevel.error,
        custom: false,
        compatibility: false,
        hardwareDecode: true,
        videoOutput: 'gpu',
        hardwareDecoder: 'auto',
        audioOutput: 'openal',
      );
      expect(k1, isNot(k2));

      final resetStarted = Completer<void>();
      final finishReset = Completer<bool>();
      var disposedCount = 0;
      final pool = PlayerPool(
        resetEntry: (_) {
          resetStarted.complete();
          return finishReset.future;
        },
        disposeEntry: (_) async {
          disposedCount++;
        },
      );
      final entry = PooledPlayerEntry(
        player: _FakePlayer(),
        videoController: _PoolUnusedVideoController(),
        configKey: k1,
      );
      final releaseFuture = pool.release(entry, allowPool: true);
      await resetStarted.future;
      await pool.clear();
      finishReset.complete(true);
      await releaseFuture;
      expect(pool.hasStandby, isFalse);
      expect(disposedCount, 1);
    });

    testWidgets('displayCover 在详情到达前使用初始封面，resetRoom 后更新并重置首帧标记',
        (tester) async {
      Get.put<AppSettingsController>(_TestSettings());
      addTearDown(Get.reset);
      final site = Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TestSite());
      final room = _TestRoom(
        site,
        windows: true,
        initialCover: 'https://cover.example/card1.jpg',
      );
      expect(room.displayCover, 'https://cover.example/card1.jpg');

      room.firstFrameRendered.value = true;
      room.detail.value = LiveRoomDetail(
        roomId: '100',
        title: 't',
        cover: 'https://cover.example/detail1.jpg',
        userName: 'u',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      expect(room.displayCover, 'https://cover.example/detail1.jpg');

      room.resetRoom(
        site,
        '200',
        initialCover: 'https://cover.example/card2.jpg',
      );
      expect(room.firstFrameRendered.value, isFalse);
      expect(room.detail.value, isNull);
      expect(room.displayCover, 'https://cover.example/card2.jpg');
      room.disposeStream();
    });
  });
}

class _PoolUnusedVideoController implements VideoController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
