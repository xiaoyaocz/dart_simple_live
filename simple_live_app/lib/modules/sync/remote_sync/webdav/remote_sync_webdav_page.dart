import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/sync/remote_sync/webdav/remote_sync_webdav_controller.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';

class RemoteSyncWebDAVPage extends GetView<RemoteSyncWebDAVController> {
  const RemoteSyncWebDAVPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appTopBar(
        context,
        title: const Text("WebDAV同步"),
      ),
      body: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          SettingsCard(
            child: Obx(
              () => Column(
                children: controller.notLogin.value
                    ? [
                        ListTile(
                          title: const Text("点击登录"),
                          leading: const Icon(Icons.login),
                          subtitle: const Text("登录后可以同步您的所有数据"),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Get.toNamed(RoutePath.kRemoteSyncWebDavConfig);
                          },
                        ),
                      ]
                    : [
                        ListTile(
                          title: const Text("已登录"),
                          leading: const Icon(Icons.cloud_circle_outlined),
                          subtitle: Text(controller.user.value),
                          trailing: const Icon(Icons.logout),
                          onTap: controller.isSyncing.value
                              ? null
                              : () => controller.onLogout(),
                        ),
                        AppStyle.divider,
                        ListTile(
                          title: const Text("上传并补充未关注的"),
                          enabled: !controller.isSyncing.value,
                          subtitle: Text(
                              "保留云端已有关注、标签和顺序\n上次上传：${controller.lastUploadTime}"),
                          leading: const Icon(Icons.cloud_upload_outlined),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: controller.isSyncing.value
                              ? null
                              : () async {
                                  await controller.doWebDAVUpload();
                                },
                        ),
                        AppStyle.divider,
                        ListTile(
                          title: const Text("下载并补充未关注的"),
                          enabled: !controller.isSyncing.value,
                          subtitle: Text(
                              "保留本机已有关注、标签和顺序\n上次下载：${controller.lastRecoverTime}"),
                          leading: const Icon(Icons.cloud_download_outlined),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.settings),
                                onPressed: controller.isSyncing.value
                                    ? null
                                    : showSetting,
                              ),
                              const Icon(Icons.chevron_right),
                            ],
                          ),
                          onTap: controller.isSyncing.value
                              ? null
                              : () async {
                                  await controller.doWebDAVRecovery();
                                },
                          onLongPress:
                              controller.isSyncing.value ? null : showSetting,
                        ),
                        AppStyle.divider,
                        SwitchListTile(
                          secondary: const Icon(Icons.sync),
                          title: const Text("自动同步"),
                          subtitle: Text(
                            controller.lastAutoSyncStatus.isEmpty
                                ? "启动自动拉取合并，关注/标签/屏蔽词变更后自动上传"
                                : "启动自动拉取合并，变更后自动上传\n${controller.lastAutoSyncStatus}",
                          ),
                          value: controller.autoSyncEnabled,
                          onChanged: controller.isSyncing.value
                              ? null
                              : controller.setAutoSyncEnabled,
                        ),
                        AppStyle.divider,
                        SwitchListTile(
                          secondary: const Icon(Icons.wifi),
                          title: const Text("仅 Wi-Fi 自动同步"),
                          subtitle: const Text("移动流量下暂存变更，连接 Wi-Fi 后自动上传"),
                          value: controller.webDavWifiOnly,
                          onChanged: controller.isSyncing.value
                              ? null
                              : controller.setWebDavWifiOnly,
                        ),
                      ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void showSetting() {
    Utils.showBottomSheet(
      title: '下载补充选项（保留本机已有数据）',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppStyle.divider,
          Obx(
            () => CheckboxListTile(
              secondary: const Icon(Remix.heart_line),
              title: const Text("同步关注列表"),
              value: controller.isSyncFollows.value,
              controlAffinity: ListTileControlAffinity.trailing,
              onChanged: controller.isSyncing.value
                  ? null
                  : (value) => controller.changeIsSyncFollows(),
            ),
          ),
          AppStyle.divider,
          Obx(
            () => CheckboxListTile(
              secondary: const Icon(Icons.history),
              title: const Text("同步播放历史记录"),
              value: controller.isSyncHistories.value,
              controlAffinity: ListTileControlAffinity.trailing,
              onChanged: controller.isSyncing.value
                  ? null
                  : (value) => controller.changeIsSyncHistories(),
            ),
          ),
          AppStyle.divider,
          Obx(
            () => CheckboxListTile(
              secondary: const Icon(Remix.shield_keyhole_line),
              title: const Text("同步屏蔽字"),
              value: controller.isSyncBlockWord.value,
              controlAffinity: ListTileControlAffinity.trailing,
              onChanged: controller.isSyncing.value
                  ? null
                  : (value) => controller.changeIsSyncBlockWord(),
            ),
          ),
          AppStyle.divider,
          Obx(
            () => CheckboxListTile(
              secondary: const Icon(Remix.account_circle_line),
              title: const Text("同步哔哩哔哩账号"),
              value: controller.isSyncBilibiliAccount.value,
              controlAffinity: ListTileControlAffinity.trailing,
              onChanged: controller.isSyncing.value
                  ? null
                  : (value) => controller.changeIsSyncBilibiliAccount(),
            ),
          ),
          AppStyle.divider,
        ],
      ),
    );
  }
}
