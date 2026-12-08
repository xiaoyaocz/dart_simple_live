import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';
import 'package:simple_live_app/widgets/settings/settings_menu.dart';
import 'package:simple_live_app/widgets/settings/settings_number.dart';
import 'package:simple_live_app/widgets/settings/settings_switch.dart';

class PlaySettingsPage extends GetView<AppSettingsController> {
  const PlaySettingsPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final overridePlatform = debugDefaultTargetPlatformOverride;
    final showWindowsEnhancements =
        overridePlatform == TargetPlatform.windows ||
            (overridePlatform == null && Platform.isWindows);
    final showMobileSettings =
        overridePlatform == TargetPlatform.android ||
            overridePlatform == TargetPlatform.iOS ||
            (overridePlatform == null && (Platform.isAndroid || Platform.isIOS));
    return Scaffold(
      appBar: appTopBar(
        context,
        title: const Text("直播间设置"),
      ),
      body: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          Padding(
            padding: AppStyle.edgeInsetsA12.copyWith(top: 0),
            child: Text(
              "播放器",
              style: Get.textTheme.titleSmall,
            ),
          ),
          SettingsCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Obx(
                  () => SettingsSwitch(
                    title: "进入后台自动暂停",
                    value: controller.playerAutoPause.value,
                    onChanged: (e) {
                      controller.setPlayerAutoPause(e);
                    },
                  ),
                ),
                AppStyle.divider,
                Obx(
                  () => SettingsMenu<int>(
                    title: "画面尺寸",
                    value: controller.scaleMode.value,
                    valueMap: const {
                      0: "适应",
                      1: "拉伸",
                      2: "铺满",
                      3: "16:9",
                      4: "4:3",
                    },
                    onChanged: (e) {
                      controller.setScaleMode(e);
                    },
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: AppStyle.edgeInsetsA12.copyWith(top: 24),
            child: Text(
              "直播间",
              style: Get.textTheme.titleSmall,
            ),
          ),
          SettingsCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Obx(
                  () => SettingsSwitch(
                    title: "进入直播间自动全屏",
                    value: controller.autoFullScreen.value,
                    onChanged: (e) {
                      controller.setAutoFullScreen(e);
                    },
                  ),
                ),
                AppStyle.divider,
                Obx(
                  () => Visibility(
                    visible: Platform.isAndroid,
                    child: SettingsSwitch(
                      title: "进入小窗隐藏弹幕",
                      value: controller.pipHideDanmu.value,
                      onChanged: (e) {
                        controller.setPIPHideDanmu(e);
                      },
                    ),
                  ),
                ),
                AppStyle.divider,
                Obx(
                  () => SettingsSwitch(
                    title: "播放器中显示SC",
                    value: controller.playershowSuperChat.value,
                    onChanged: (e) {
                      controller.setPlayerShowSuperChat(e);
                    },
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: AppStyle.edgeInsetsA12.copyWith(top: 24),
            child: Text(
              "聊天区",
              style: Get.textTheme.titleSmall,
            ),
          ),
          SettingsCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Obx(
                  () => SettingsNumber(
                    title: "文字大小",
                    value: controller.chatTextSize.value.toInt(),
                    min: 8,
                    max: 36,
                    onChanged: (e) {
                      controller.setChatTextSize(e.toDouble());
                    },
                  ),
                ),
                AppStyle.divider,
                Obx(
                  () => SettingsNumber(
                    title: "上下间隔",
                    value: controller.chatTextGap.value.toInt(),
                    min: 0,
                    max: 12,
                    onChanged: (e) {
                      controller.setChatTextGap(e.toDouble());
                    },
                  ),
                ),
                AppStyle.divider,
                Obx(
                  () => SettingsSwitch(
                    title: "气泡样式",
                    value: controller.chatBubbleStyle.value,
                    onChanged: (e) {
                      controller.setChatBubbleStyle(e);
                    },
                  ),
                ),
              ],
            ),
          ),
          if (showWindowsEnhancements) ...[
            Padding(
              padding: AppStyle.edgeInsetsA12.copyWith(top: 24),
              child: Text(
                "画质增强",
                style: Get.textTheme.titleSmall,
              ),
            ),
            SettingsCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Obx(
                    () => SettingsSwitch(
                      title: "AI 超分增强（FSRCNNX）",
                      subtitle: "1080p 放大到 2K/4K 时锐化细节；独显推荐，低配或想省电可关闭",
                      value: controller.windowsSuperResolution.value,
                      onChanged: controller.setWindowsSuperResolution,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: AppStyle.edgeInsetsA12.copyWith(top: 24),
              child: Text(
                "音频与音量共存",
                style: Get.textTheme.titleSmall,
              ),
            ),
            SettingsCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Obx(
                    () => SettingsSwitch(
                      title: "防止压低其他软件音量",
                      subtitle:
                          "保留共享混音余量并限制峰值，避免看直播时 USB/蓝牙耳机或 FxSound 压低其他程序声音",
                      value: controller.windowsAudioCoexistence.value,
                      onChanged: controller.setWindowsAudioCoexistence,
                    ),
                  ),
                  AppStyle.divider,
                  Obx(
                    () => SettingsMenu<String>(
                      title: "Windows 音频输出模式",
                      subtitle:
                          "默认禁用独占模式；如特定耳机或虚拟声卡仍有异常，可切至 OpenAL（重进直播间生效）",
                      value: controller.windowsAudioOutput.value,
                      valueMap: const {
                        'auto': 'WASAPI 共享（默认）',
                        'openal': 'OpenAL 共享（耳机/FxSound 兼容）',
                      },
                      onChanged: controller.setWindowsAudioOutput,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (showMobileSettings) ...[
            Padding(
              padding: AppStyle.edgeInsetsA12.copyWith(top: 24),
              child: Text(
                "移动端体验与省电",
                style: Get.textTheme.titleSmall,
              ),
            ),
            SettingsCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Obx(
                    () => SettingsMenu<int>(
                      title: "性能模式",
                      subtitle: "按设备性能调整默认起步画质、同屏弹幕与追帧上限；手选画质仍以手动为准",
                      value: controller.performanceMode.value,
                      valueMap: const {
                        0: "自动",
                        1: "流畅",
                        2: "均衡",
                        3: "极致",
                      },
                      onChanged: controller.setPerformanceMode,
                    ),
                  ),
                  AppStyle.divider,
                  Obx(
                    () => SettingsSwitch(
                      title: "后台听播暂停弹幕连接",
                      subtitle: "应用切到后台时暂停弹幕 WebSocket，返回前台自动重连，降低后台耗电与流量",
                      value: controller.backgroundPauseDanmaku.value,
                      onChanged: controller.setBackgroundPauseDanmaku,
                    ),
                  ),
                  AppStyle.divider,
                  Obx(
                    () => SettingsSwitch(
                      title: "重力感应自动横竖屏",
                      subtitle: "横屏握持自动进入全屏，竖屏握持自动退出；遵循系统自动旋转开关",
                      value: controller.autoRotateFullScreen.value,
                      onChanged: controller.setAutoRotateFullScreen,
                    ),
                  ),
                  AppStyle.divider,
                  Obx(
                    () => SettingsSwitch(
                      title: "弱网自动降档",
                      subtitle: "默认关闭；弱网连续卡顿时自动下调一档清晰度，网络稳定后自动恢复",
                      value: controller.weakNetworkAutoDowngrade.value,
                      onChanged: controller.setWeakNetworkAutoDowngrade,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
