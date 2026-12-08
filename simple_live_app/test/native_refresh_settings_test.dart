import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/modules/settings/play_settings_page.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  void setWindowsSuperResolution(bool e) => windowsSuperResolution.value = e;

  @override
  void setWindowsAudioCoexistence(bool e) =>
      windowsAudioCoexistence.value = e;

  @override
  void setWindowsAudioOutput(String e) =>
      windowsAudioOutput.value = e == 'openal' ? 'openal' : 'auto';

  @override
  void setBackgroundPauseDanmaku(bool e) => backgroundPauseDanmaku.value = e;

  @override
  void setAutoRotateFullScreen(bool e) => autoRotateFullScreen.value = e;

  @override
  void setWeakNetworkAutoDowngrade(bool e) =>
      weakNetworkAutoDowngrade.value = e;

  @override
  void setPerformanceMode(int e) => performanceMode.value = e.clamp(0, 3);
}

void main() {
  testWidgets('直播间设置只显示观看偏好，性能策略没有开关', (tester) async {
    final settings = Get.put<AppSettingsController>(_Settings());
    try {
      await tester.pumpWidget(const GetMaterialApp(home: PlaySettingsPage()));
      expect(find.text('画面尺寸'), findsOneWidget);
      expect(find.text('进入后台自动暂停'), findsOneWidget);
      for (final title in [
        '屏幕刷新率',
        '系统管理',
        '硬件解码',
        '原生高帧率优先',
        '播放器缓冲上限',
        '缓冲策略',
        '直播延迟自动追帧',
        '卡顿自动降清晰度',
        '开播线路测速优选',
        '默认清晰度',
        '数据网络清晰度',
      ]) {
        expect(find.text(title), findsNothing);
      }

      if (Platform.isWindows) {
        expect(find.text('弱网自动降档'), findsNothing);
        expect(find.text('性能模式'), findsNothing);
        final superRes = find.text('AI 超分增强（FSRCNNX）');
        await tester.scrollUntilVisible(superRes, 120);
        expect(superRes, findsOneWidget);
        expect(find.text('动态画面平滑（补帧）'), findsNothing);
        expect(find.text('WASAPI 音频独占'), findsNothing);

        await tester.tap(superRes);
        await tester.pump();
        expect(settings.windowsSuperResolution.value, isFalse);

        final coexistence = find.text('防止压低其他软件音量');
        await tester.scrollUntilVisible(coexistence, 120);
        expect(coexistence, findsOneWidget);
        expect(settings.windowsAudioCoexistence.value, isTrue);
        await tester.tap(coexistence);
        await tester.pump();
        expect(settings.windowsAudioCoexistence.value, isFalse);

        final winAudio = find.text('Windows 音频输出模式');
        await tester.scrollUntilVisible(winAudio, 120);
        expect(winAudio, findsOneWidget);
        await tester.tap(winAudio);
        await tester.pumpAndSettle();
        await tester.tap(find.text('OpenAL 共享（耳机/FxSound 兼容）'));
        await tester.pumpAndSettle();
        expect(settings.windowsAudioOutput.value, 'openal');
      }
    } finally {
      Get.reset();
    }
  });

  testWidgets('手机端直播间设置移除画质与流畅增强并保留移动端体验与省电开关', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final settings = Get.put<AppSettingsController>(_Settings());
    try {
      await tester.pumpWidget(const GetMaterialApp(home: PlaySettingsPage()));
      expect(find.text('AI 超分增强（FSRCNNX）'), findsNothing);
      expect(find.text('防止压低其他软件音量'), findsNothing);
      expect(find.text('Windows 音频输出模式'), findsNothing);
      expect(find.text('WASAPI 音频独占'), findsNothing);
      expect(find.text('画质与流畅增强'), findsNothing);
      expect(find.text('画面去色带（Deband）'), findsNothing);
      expect(find.text('高刷动态画面平滑（补帧）'), findsNothing);

      final section = find.text('移动端体验与省电');
      await tester.scrollUntilVisible(section, 120);
      expect(section, findsOneWidget);

      final perfMode = find.text('性能模式');
      await tester.scrollUntilVisible(perfMode, 120);
      expect(perfMode, findsOneWidget);
      expect(find.text('自动'), findsOneWidget);
      await tester.tap(perfMode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('流畅'));
      await tester.pumpAndSettle();
      expect(settings.performanceMode.value, 1);

      final pauseDanmaku = find.text('后台听播暂停弹幕连接');
      await tester.scrollUntilVisible(pauseDanmaku, 120);
      expect(pauseDanmaku, findsOneWidget);
      await tester.tap(pauseDanmaku);
      await tester.pump();
      expect(settings.backgroundPauseDanmaku.value, isFalse);

      final autoRotate = find.text('重力感应自动横竖屏');
      await tester.scrollUntilVisible(autoRotate, 120);
      expect(autoRotate, findsOneWidget);
      await tester.tap(autoRotate);
      await tester.pump();
      expect(settings.autoRotateFullScreen.value, isTrue);

      final autoDowngrade = find.text('弱网自动降档');
      await tester.scrollUntilVisible(autoDowngrade, 120);
      expect(autoDowngrade, findsOneWidget);
      expect(settings.weakNetworkAutoDowngrade.value, isFalse);
      await tester.tap(autoDowngrade);
      await tester.pump();
      expect(settings.weakNetworkAutoDowngrade.value, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      Get.reset();
    }
  });
}
