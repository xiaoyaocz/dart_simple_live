import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/sync/remote_sync/room/remote_sync_room_controller.dart';
import 'package:simple_live_app/services/signalr_service.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';

class RemoteSyncRoomPage extends GetView<RemoteSyncRoomController> {
  const RemoteSyncRoomPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("数据同步"),
        actions: [
          Padding(
            padding: AppStyle.edgeInsetsH12,
            child: StreamBuilder<SignalRConnectionState>(
              stream: controller.signalR.stateStream,
              builder: (context, snapshot) {
                if (snapshot.hasData) {
                  switch (snapshot.data) {
                    case SignalRConnectionState.connected:
                      return Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Colors.green,
                              shape: BoxShape.circle,
                            ),
                          ),
                          AppStyle.hGap8,
                          const Text(
                            '已连接',
                            style: TextStyle(
                              fontSize: 14,
                            ),
                          ),
                        ],
                      );
                    case SignalRConnectionState.disconnected:
                      return Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                          ),
                          AppStyle.hGap8,
                          const Text(
                            '断开连接',
                            style: TextStyle(
                              fontSize: 14,
                            ),
                          ),
                        ],
                      );
                    default:
                      return const Row(
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          ),
                          Text(
                            '连接中',
                            style: TextStyle(
                              fontSize: 14,
                            ),
                          ),
                        ],
                      );
                  }
                }
                return const SizedBox();
              },
            ),
          ),
        ],
      ),
      body: ListView(
        padding: AppStyle.edgeInsetsA12.copyWith(top: 0),
        children: [
          SettingsCard(
            child: ListTile(
              visualDensity: VisualDensity.compact,
              leading: const Icon(Remix.cloud_line),
              title: Text("当前服务：${SignalRService.configuredServerLabel}"),
              subtitle: Text(
                "${SignalRService.configuredUrl}\n"
                "加入方必须选择相同服务；自建服务器与 Cloudflare 的房间不互通。",
              ),
            ),
          ),
          AppStyle.vGap12,
          Visibility(
            visible: controller.roomId.isEmpty,
            child: SettingsCard(
              child: ListTile(
                visualDensity: VisualDensity.compact,
                leading: const Icon(Remix.timer_line),
                title: Obx(
                  () => Text(
                    "${controller.countDown.value}秒后房间将会自动关闭",
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: AppStyle.edgeInsetsA12,
            child: Text(
              "房间号",
              style: Get.textTheme.titleSmall,
            ),
          ),
          SettingsCard(
            child: Obx(
              () => ListTile(
                contentPadding: AppStyle.edgeInsetsL12,
                title: SelectableText(
                  controller.currentRoomId.value,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                trailing: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.copy,
                        size: 20,
                      ),
                      onPressed: controller.hasValidRoomId
                          ? () {
                              Utils.copyToClipboard(
                                  controller.currentRoomId.value);
                            }
                          : null,
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.qr_code,
                        size: 20,
                      ),
                      onPressed: controller.hasValidRoomId
                          ? controller.showQRInfo
                          : null,
                    ),
                    AppStyle.hGap4,
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: AppStyle.edgeInsetsA12.copyWith(top: 12),
            child: Text(
              "同步数据至其他设备",
              style: Get.textTheme.titleSmall,
            ),
          ),
          SettingsCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Remix.heart_line),
                  title: const Text("发送关注列表"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncFollow();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Icons.history),
                  title: const Text("发送观看记录"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncHistory();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Remix.shield_keyhole_line),
                  title: const Text("发送弹幕屏蔽词"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncBlockedWord();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Remix.account_circle_line),
                  title: const Text("发送哔哩哔哩账号"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncBiliAccount();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: Image.asset('assets/images/douyu.png',
                      width: 36, height: 36),
                  title: const Text("发送斗鱼账号"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncDouyuAccount();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Icons.music_note),
                  title: const Text("发送抖音账号"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncDouyinAccount();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: const Text("发送快手账号"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncKuaishouAccount();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: const Text("发送虎牙账号"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncHuyaAccount();
                  },
                ),
                AppStyle.divider,
                ListTile(
                  leading: const Icon(Icons.live_tv_outlined),
                  title: const Text("发送IPTV频道收藏"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    controller.syncIptvFavorite();
                  },
                ),
              ],
            ),
          ),
          Padding(
            padding: AppStyle.edgeInsetsA12.copyWith(top: 12),
            child: Text(
              "已连接设备",
              style: Get.textTheme.titleSmall,
            ),
          ),
          SettingsCard(
            child: Obx(
              () => ListView.separated(
                padding: EdgeInsets.zero,
                itemCount: controller.roomUsers.length,
                shrinkWrap: true,
                separatorBuilder: (context, index) => AppStyle.divider,
                physics: const NeverScrollableScrollPhysics(),
                itemBuilder: (BuildContext context, int index) {
                  var user = controller.roomUsers[index];
                  return ListTile(
                    visualDensity: VisualDensity.compact,
                    leading: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: buildIcon(user.platform),
                      ),
                    ),
                    title: Text.rich(
                      TextSpan(
                        text: user.shortId,
                        style: const TextStyle(fontSize: 16),
                        children: user.isCreator!
                            ? [
                                WidgetSpan(
                                  child: Container(
                                    margin: AppStyle.edgeInsetsL4,
                                    padding: AppStyle.edgeInsetsH4,
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.blue),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      "创建者",
                                      style: TextStyle(
                                        color: Colors.blue,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ),
                              ]
                            : null,
                      ),
                    ),
                    subtitle: Text("${user.app} - v${user.version}"),
                    trailing: Visibility(
                      visible: controller.signalR.hubConnection.connectionId ==
                          user.connectionId,
                      child: const Text(
                        "本机",
                      ),
                    ),
                  );
                },
              ),
            ),
          )
        ],
      ),
    );
  }

  Widget buildIcon(String platform) {
    if (platform == "android") {
      return const Icon(Remix.android_line);
    } else if (platform == "ios") {
      return const Icon(Remix.apple_line);
    } else if (platform == "tv") {
      return const Icon(Remix.tv_2_line);
    } else if (platform == "windows") {
      return const Icon(Remix.microsoft_fill);
    } else if (platform == "xbox") {
      return const Icon(Remix.xbox_line);
    } else if (platform == "macos") {
      return const Icon(Remix.mac_line);
    } else if (platform == "linux") {
      return const Icon(Remix.ubuntu_line);
    } else {
      return const Icon(Remix.device_line);
    }
  }
}
