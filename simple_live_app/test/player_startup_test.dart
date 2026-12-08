import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_app/modules/live_room/player/windows_video_quality.dart';
import 'package:simple_live_app/modules/multi_view/multi_view_controller.dart';
import 'package:simple_live_app/services/windows_shader_assets.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Native implements NativePlayer {
  final properties = <String, String>{};
  int writes = 0;
  Completer<void>? firstWriteGate;
  @override
  Future<void> setProperty(String property, String value,
      {bool waitForInitialization = true}) async {
    properties[property] = value;
    writes++;
    if (writes == 1 && firstWriteGate != null) {
      await firstWriteGate!.future;
    }
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements Player {
  @override
  final NativePlayer platform = _Native();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness with PlayerMixin {
  final _fake = _Player();
  @override
  Player get player => _fake;
}

class _AndroidHarness with PlayerMixin {
  final _fake = _Player();
  @override
  Player get player => _fake;
  @override
  bool get isWindowsPlayback => false;
  @override
  bool get isAndroidPlayback => true;
  @override
  bool get isIosPlayback => false;
  @override
  double get windowsDisplayHz => 120.0;
}

class _IosHarness with PlayerMixin {
  final _fake = _Player();
  @override
  Player get player => _fake;
  @override
  bool get isWindowsPlayback => false;
  @override
  bool get isAndroidPlayback => false;
  @override
  bool get isIosPlayback => true;
  @override
  double get windowsDisplayHz => 120.0;
}

class _AndroidMultiViewRuntime extends MultiViewTileRuntime {
  _AndroidMultiViewRuntime(super.index);
  @override
  bool get isWindowsPlayback => false;
  @override
  bool get isAndroidPlayback => true;
  @override
  bool get isIosPlayback => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Get.put<AppSettingsController>(_Settings());
    WindowsShaderAssets.testOverrideResolver = () => 'C:/shaders/FSRCNNX.glsl';
  });
  tearDown(() {
    WindowsShaderAssets.testOverrideResolver = null;
    Get.reset();
  });

  test('起播缓冲按平台配置，保留缓存上限与断流保护', () async {
    final controller = _Harness();
    await Future.wait([controller.initializePlayer(), controller.initializePlayer()]);
    final native = controller.player.platform as _Native;
    expect(native.properties['cache-pause-wait'], Platform.isWindows ? '1.0' : '1.5');
    expect(native.properties['cache-pause-initial'], 'yes');
    expect(native.properties['cache-pause'], 'yes');
    expect(native.properties['cache-secs'], Platform.isWindows ? '30' : '20');
    expect(native.properties['demuxer-max-back-bytes'], '0');
    expect(native.properties['cache-on-disk'], 'no');
    expect(native.properties['interpolation'], 'no');
    expect(native.properties['video-sync'], 'audio');
    expect(native.properties['audio-pitch-correction'], 'yes');
    expect(native.properties['audio-resample-cutoff'], '0.96');
    if (Platform.isWindows) {
      expect(native.properties['audio-buffer'], '0.5');
      expect(native.properties['scale'], 'ewa_lanczossharp');
      expect(native.properties['cscale'], 'spline36');
      expect(native.properties['dscale'], 'mitchell');
      expect(native.properties['correct-downscaling'], 'yes');
      expect(native.properties['linear-downscaling'], 'yes');
      expect(native.properties['sigmoid-upscaling'], 'yes');
      expect(native.properties['dither-depth'], 'auto');
      expect(native.properties['tone-mapping'], 'bt.2446a');
      expect(native.properties['hdr-compute-peak'], 'yes');
      expect(native.properties['deband'], 'yes');
      expect(native.properties['deband-iterations'], '1');
      expect(native.properties['deband-threshold'], '35');
      expect(native.properties['deband-range'], '16');
      expect(native.properties['deband-grain'], '12');
      expect(native.properties['glsl-shaders'], 'C:/shaders/FSRCNNX.glsl');
      expect(native.properties['ytdl'], 'no');
      expect(native.properties['audio-exclusive'], 'no');
      expect(native.properties.containsKey('volume-gain'), isFalse);
      expect(native.properties.containsKey('af'), isFalse);
      expect(native.properties.containsKey('ao'), isFalse);
    }
    expect(native.properties.containsKey('fps'), isFalse);
    expect(native.properties.containsKey('vf'), isFalse);
    expect(native.properties.containsKey('override-display-fps'), isFalse);
    final writes = native.writes;
    await controller.initializePlayer();
    expect(native.writes, writes);
  });

  test('Windows 在首个播放器设置完成前并行定位超分资源', () async {
    if (!Platform.isWindows) return;
    final controller = _Harness();
    final native = controller.player.platform as _Native;
    final gate = native.firstWriteGate = Completer<void>();
    var resolved = false;
    WindowsShaderAssets.testOverrideResolver = () {
      resolved = true;
      return 'C:/shaders/FSRCNNX.glsl';
    };
    final initialized = controller.initializePlayer();
    try {
      await Future<void>.delayed(Duration.zero);
      expect(resolved, isTrue);
      expect(native.properties.containsKey('glsl-shaders'), isFalse);
    } finally {
      gate.complete();
      await initialized;
    }
    expect(native.properties['glsl-shaders'], 'C:/shaders/FSRCNNX.glsl');
  });

  test('Windows 直播关闭音频独占与插帧，保留超分设置', () async {
    if (!Platform.isWindows) return;
    final settings = AppSettingsController.instance;
    settings.windowsSuperResolution.value = false;

    final controller = _Harness();
    final native = controller.player.platform as _Native;
    native.properties['video-sync'] = 'display-resample';
    native.properties['interpolation'] = 'yes';
    native.properties['audio-exclusive'] = 'yes';
    await controller.initializePlayer();
    expect(native.properties['glsl-shaders'], '');
    expect(native.properties['video-sync'], 'audio');
    expect(native.properties['interpolation'], 'no');
    expect(native.properties.containsKey('tscale'), isFalse);
    expect(native.properties.containsKey('override-display-fps'), isFalse);
    expect(native.properties.containsKey('ao'), isFalse);
    expect(native.properties['audio-exclusive'], 'no');
  });

  test('Windows 铺满按裁切前尺寸渲染，避免 Flutter 再放大', () {
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 2560,
        viewportHeight: 1440,
        devicePixelRatio: 1,
        sourceWidth: 960,
        sourceHeight: 720,
        scaleMode: 2,
      ),
      (width: 2560, height: 1920),
    );
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 1440,
        viewportHeight: 1080,
        devicePixelRatio: 1,
        sourceWidth: 1920,
        sourceHeight: 1080,
        scaleMode: 2,
      ),
      (width: 1920, height: 1080),
    );
  });

  test('Windows 视口物理分辨率计算匹配 2K/4K/小窗与竖屏限制', () {
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 1920,
        viewportHeight: 1080,
        devicePixelRatio: 1.3333333,
        sourceWidth: 1920,
        sourceHeight: 1080,
        scaleMode: 0,
      ),
      (width: 2560, height: 1440),
    );
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 2560,
        viewportHeight: 1440,
        devicePixelRatio: 1.5,
        sourceWidth: 1920,
        sourceHeight: 1080,
        scaleMode: 0,
      ),
      (width: 3840, height: 2160),
    );
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 640,
        viewportHeight: 360,
        devicePixelRatio: 1.0,
        sourceWidth: 1920,
        sourceHeight: 1080,
        scaleMode: 0,
      ),
      (width: 640, height: 360),
    );
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 5120,
        viewportHeight: 2880,
        devicePixelRatio: 1.5,
        sourceWidth: 1920,
        sourceHeight: 1080,
        scaleMode: 0,
      ),
      (width: 3840, height: 2160),
    );
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 1920,
        viewportHeight: 1080,
        devicePixelRatio: 1.0,
        sourceWidth: 1080,
        sourceHeight: 1920,
        scaleMode: 0,
      ),
      (width: 608, height: 1080),
    );
    expect(
      WindowsVideoQuality.computeOutputSize(
        viewportWidth: 1200,
        viewportHeight: 800,
        devicePixelRatio: 1.0,
        sourceWidth: 1920,
        sourceHeight: 1080,
        scaleMode: 1,
      ),
      (width: 1200, height: 800),
    );
  });

  test('多画面模式在 Windows 端对齐高画质缩放与去色带，不启用重着色器与独占音频', () async {
    final runtime = MultiViewTileRuntime(0);
    final fake = _Player();
    await runtime.configurePlayerForTest(fake);
    final native = fake.platform as _Native;
    expect(native.properties['interpolation'], 'no');
    expect(native.properties['video-sync'], 'audio');
    expect(native.properties['cache-secs'], Platform.isWindows ? '20' : '15');
    if (Platform.isWindows) {
      expect(native.properties['scale'], 'ewa_lanczossharp');
      expect(native.properties['cscale'], 'spline36');
      expect(native.properties['deband'], 'yes');
      expect(native.properties['audio-buffer'], '0.5');
      expect(native.properties['demuxer-max-back-bytes'], '0');
      expect(native.properties['cache-pause-wait'], '1.0');
      expect(native.properties.containsKey('glsl-shaders'), isFalse);
      expect(native.properties['ytdl'], 'no');
      expect(native.properties['audio-exclusive'], 'no');
      expect(native.properties.containsKey('volume-gain'), isFalse);
      expect(native.properties.containsKey('af'), isFalse);
      expect(native.properties.containsKey('ao'), isFalse);
    }
  });

  test('Windows 默认使用 WASAPI 共享音频，不注入音量压低滤镜或覆盖 ao', () async {
    if (!Platform.isWindows) return;

    final controller = _Harness();
    await controller.initializePlayer();
    final native = controller.player.platform as _Native;
    expect(native.properties['audio-exclusive'], 'no');
    expect(native.properties['audio-buffer'], '0.5');
    expect(native.properties['audio-resample-cutoff'], '0.96');
    expect(native.properties['audio-pitch-correction'], 'yes');
    expect(native.properties['ytdl'], 'no');
    expect(native.properties.containsKey('volume-gain'), isFalse);
    expect(native.properties.containsKey('af'), isFalse);
    expect(native.properties.containsKey('ao'), isFalse);

    final runtime = MultiViewTileRuntime(0);
    final fake = _Player();
    await runtime.configurePlayerForTest(fake);
    final multiNative = fake.platform as _Native;
    expect(multiNative.properties['audio-exclusive'], 'no');
    expect(multiNative.properties['audio-buffer'], '0.5');
    expect(multiNative.properties['audio-resample-cutoff'], '0.96');
    expect(multiNative.properties['audio-pitch-correction'], 'yes');
    expect(multiNative.properties['ytdl'], 'no');
    expect(multiNative.properties.containsKey('volume-gain'), isFalse);
    expect(multiNative.properties.containsKey('af'), isFalse);
    expect(multiNative.properties.containsKey('ao'), isFalse);
  });

  test('Android 端直连并对齐 Windows 均衡起播，保留移动端渲染和缓冲保护',
      () async {
    final controller = _AndroidHarness();
    await controller.initializePlayer();
    final native = controller.player.platform as _Native;
    expect(native.properties['scale'], 'bilinear');
    expect(native.properties['cscale'], 'bilinear');
    expect(native.properties['dscale'], 'bilinear');
    expect(native.properties['correct-downscaling'], 'no');
    expect(native.properties['linear-downscaling'], 'no');
    expect(native.properties['dither'], 'no');
    expect(native.properties['dither-depth'], 'no');
    expect(native.properties['sigmoid-upscaling'], 'no');
    expect(native.properties['hdr-compute-peak'], 'no');
    expect(native.properties['fbo-format'], 'rgba8');
    expect(native.properties.containsKey('tone-mapping'), isFalse);
    expect(native.properties['audio-buffer'], '0.3');
    expect(native.properties['audio-resample-cutoff'], '0.96');
    expect(native.properties['audio-pitch-correction'], 'yes');
    expect(native.properties['ao'], 'audiotrack,opensles');
    expect(native.properties['deband'], 'no');
    expect(native.properties['interpolation'], 'no');
    expect(native.properties['video-sync'], 'audio');
    expect(native.properties['http-proxy'], '');
    expect(native.properties['cache-pause-wait'], '1.5');
    expect(native.properties['cache-secs'], '15');
    expect(native.properties['demuxer-max-back-bytes'], '0');
    expect(native.properties.containsKey('force-seekable'), isFalse);
    expect(native.properties.containsKey('glsl-shaders'), isFalse);
    expect(native.properties.containsKey('audio-exclusive'), isFalse);
    expect(native.properties.containsKey('volume-gain'), isFalse);
    expect(native.properties.containsKey('af'), isFalse);
    expect(native.properties.containsKey('override-display-fps'), isFalse);
    expect(controller.playbackDiagnostics?.passiveOnlyByDefault, isTrue);
    expect(controller.playbackBufferWait(adaptive: true), '2');
  });

  test('iOS 端应用画质基线，默认关闭去色带且不写入 Android 专属 ao/force-seekable', () async {
    final controller = _IosHarness();
    await controller.initializePlayer();
    final native = controller.player.platform as _Native;
    expect(native.properties['scale'], 'spline36');
    expect(native.properties['tone-mapping'], 'bt.2446a');
    expect(native.properties['deband'], 'no');
    expect(native.properties['interpolation'], 'no');
    expect(native.properties['video-sync'], 'audio');
    expect(native.properties['audio-buffer'], '0.3');
    expect(native.properties['cache-pause-wait'], '1.5');
    expect(native.properties['demuxer-max-back-bytes'], '0');
    expect(native.properties.containsKey('ao'), isFalse);
    expect(native.properties.containsKey('volume-gain'), isFalse);
    expect(native.properties.containsKey('af'), isFalse);
    expect(native.properties.containsKey('force-seekable'), isFalse);
    expect(controller.playbackDiagnostics?.passiveOnlyByDefault, isFalse);
  });

  test('Android 多画面模式应用安全单通渲染与音频基线，清空直播回退缓冲并关闭去色带/补帧', () async {
    final runtime = _AndroidMultiViewRuntime(0);
    final fake = _Player();
    await runtime.configurePlayerForTest(fake);
    final native = fake.platform as _Native;
    expect(native.properties['http-proxy'], '');
    expect(native.properties['scale'], 'bilinear');
    expect(native.properties['cscale'], 'bilinear');
    expect(native.properties['dscale'], 'bilinear');
    expect(native.properties['linear-downscaling'], 'no');
    expect(native.properties['fbo-format'], 'rgba8');
    expect(native.properties['deband'], 'no');
    expect(native.properties.containsKey('tone-mapping'), isFalse);
    expect(native.properties['audio-buffer'], '0.3');
    expect(native.properties['ao'], 'audiotrack,opensles');
    expect(native.properties['interpolation'], 'no');
    expect(native.properties['video-sync'], 'audio');
    expect(native.properties['cache-secs'], '15');
    expect(native.properties['cache-pause-wait'], '1.5');
    expect(native.properties['demuxer-max-back-bytes'], '0');
  });
}
