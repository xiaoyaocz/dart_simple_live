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
  void setAutoRotateFullScreen(bool e) => autoRotateFullScreen.value = e;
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
        '性能模式',
        '后台听播暂停弹幕连接',
        '弱网自动降档',
        '移动端体验与省电',
      ]) {
        expect(find.text(title), findsNothing);
      }

      if (Platform.isWindows) {
        expect(find.text('重力感应自动横竖屏'), findsNothing);
        final superRes = find.text('AI 超分增强（FSRCNNX）');
        await tester.scrollUntilVisible(superRes, 120);
        expect(superRes, findsOneWidget);
        expect(find.text('动态画面平滑（补帧）'), findsNothing);
        expect(find.text('WASAPI 音频独占'), findsNothing);

        await tester.tap(superRes);
        await tester.pump();
        expect(settings.windowsSuperResolution.value, isFalse);

        expect(find.text('音频与音量共存'), findsNothing);
        expect(find.text('防止压低其他软件音量'), findsNothing);
        expect(find.text('Windows 音频输出模式'), findsNothing);
      }
    } finally {
      Get.reset();
    }
  });

  testWidgets('手机端直播间设置移除已精简项并将自动横竖屏收纳到直播间分组', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final settings = Get.put<AppSettingsController>(_Settings());
    try {
      await tester.pumpWidget(const GetMaterialApp(home: PlaySettingsPage()));
      for (final removed in [
        'AI 超分增强（FSRCNNX）',
        '音频与音量共存',
        '防止压低其他软件音量',
        'Windows 音频输出模式',
        'WASAPI 音频独占',
        '画质与流畅增强',
        '画面去色带（Deband）',
        '高刷动态画面平滑（补帧）',
        '移动端体验与省电',
        '性能模式',
        '后台听播暂停弹幕连接',
        '弱网自动降档',
      ]) {
        expect(find.text(removed), findsNothing);
      }

      final autoRotate = find.text('重力感应自动横竖屏');
      await tester.scrollUntilVisible(autoRotate, 120);
      expect(autoRotate, findsOneWidget);
      await tester.tap(autoRotate);
      await tester.pump();
      expect(settings.autoRotateFullScreen.value, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      Get.reset();
    }
  });
}
