import 'dart:io';
import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'package:simple_live_app/widgets/windows_window_chrome.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/signalr_service.dart';
import 'package:url_launcher/url_launcher_string.dart';

class MinePage extends StatelessWidget {
  const MinePage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final content = AnnotatedRegion<SystemUiOverlayStyle>(
      value: Get.isDarkMode
          ? SystemUiOverlayStyle.light.copyWith(
              systemNavigationBarColor: Colors.transparent,
            )
          : SystemUiOverlayStyle.dark.copyWith(
              systemNavigationBarColor: Colors.transparent,
            ),
      child: SafeArea(
        child: ListView(
          padding: AppStyle.edgeInsetsA4,
          children: [
            AppStyle.vGap12,
            ListTile(
              leading: Image.asset(
                'assets/images/logo.png',
                width: 56,
                height: 56,
              ),
              title: const Text(
                "Simple Live",
                style: TextStyle(height: 1.0),
              ),
              subtitle: const Text("简简单单看直播"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.dialog(AboutDialog(
                  applicationIcon: Image.asset(
                    'assets/images/logo.png',
                    width: 48,
                    height: 48,
                  ),
                  applicationName: "Simple Live",
                  applicationVersion: "简简单单看直播",
                  applicationLegalese: "Ver ${Utils.packageInfo.version}",
                ));
              },
            ),
            const Divider(
              indent: 12,
              endIndent: 12,
            ),
            _buildCard(
              context,
              children: [
                ListTile(
                  leading: const Icon(Remix.history_line),
                  title: const Text("观看记录"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kHistory);
                  },
                ),
              ],
            ),
            const Divider(
              indent: 12,
              endIndent: 12,
            ),
            ListTile(
              leading: const Icon(Remix.account_circle_line),
              title: const Text("账号管理"),
              trailing: Icon(
                Icons.chevron_right,
                color: AppColors.secondaryText(context),
              ),
              onTap: () {
                Get.toNamed(RoutePath.kSettingsAccount);
              },
            ),
            const Divider(
              indent: 12,
              endIndent: 12,
            ),
            ListTile(
              leading: const Icon(Icons.devices),
              title: const Text("数据同步"),
              trailing: Icon(
                Icons.chevron_right,
                color: AppColors.secondaryText(context),
              ),
              onTap: () {
                Get.toNamed(RoutePath.kSync);
              },
            ),
            const Divider(
              indent: 12,
              endIndent: 12,
            ),
            ListTile(
              leading: const Icon(Remix.link),
              title: const Text("链接解析"),
              trailing: Icon(
                Icons.chevron_right,
                color: AppColors.secondaryText(context),
              ),
              onTap: () {
                Get.toNamed(RoutePath.kTools);
              },
            ),
            if (Platform.isWindows) ...[
              const Divider(
                indent: 12,
                endIndent: 12,
              ),
              ListTile(
                leading: const Icon(Icons.grid_view_outlined),
                title: const Text("多画面同屏"),
                subtitle: const Text("同时观看 2/4 个直播间，单击画面切换声音"),
                trailing: Icon(
                  Icons.chevron_right,
                  color: AppColors.secondaryText(context),
                ),
                onTap: () {
                  Get.toNamed(RoutePath.kMultiView);
                },
              ),
            ],
            const Divider(
              indent: 12,
              endIndent: 12,
            ),
            _buildCard(
              context,
              children: [
                ListTile(
                  leading: const Icon(Remix.moon_line),
                  title: const Text("外观设置"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kAppstyleSetting);
                  },
                ),
                ListTile(
                  leading: const Icon(Remix.home_2_line),
                  title: const Text("主页设置"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kSettingsIndexed);
                  },
                ),
                ListTile(
                  leading: const Icon(Remix.play_circle_line),
                  title: const Text("直播设置"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kSettingsPlay);
                  },
                ),
                ListTile(
                  leading: const Icon(Remix.text),
                  title: const Text("弹幕设置"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kSettingsDanmu);
                  },
                ),
                ListTile(
                  leading: const Icon(Remix.heart_line),
                  title: const Text("关注设置"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kSettingsFollow);
                  },
                ),
                ListTile(
                  leading: const Icon(Remix.timer_2_line),
                  title: const Text("定时关闭"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kSettingsAutoExit);
                  },
                ),
                ListTile(
                  leading: const Icon(Remix.apps_line),
                  title: const Text("其他设置"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    Get.toNamed(RoutePath.kSettingsOther);
                  },
                ),
                if (kDebugMode)
                  ListTile(
                    leading: const Icon(Remix.apps_line),
                    title: const Text("测试"),
                    trailing: Icon(
                      Icons.chevron_right,
                      color: AppColors.secondaryText(context),
                    ),
                    onTap: () async {
                      SignalRService signalRService = SignalRService();
                      await signalRService.connect();
                      //Get.toNamed(RoutePath.kTest);
                      var room = await signalRService.createRoom();
                      Log.logPrint(room);
                    },
                  ),
              ],
            ),
            const Divider(
              indent: 12,
              endIndent: 12,
            ),
            _buildCard(
              context,
              children: [
                ListTile(
                  leading: const Icon(Remix.error_warning_line),
                  title: const Text("免责声明"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: Utils.showStatement,
                ),
                ListTile(
                  leading: const Icon(Remix.github_line),
                  title: const Text("开源主页"),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: AppColors.secondaryText(context),
                  ),
                  onTap: () {
                    launchUrlString(
                      "https://github.com/xiaoyaocz/dart_simple_live",
                      mode: LaunchMode.externalApplication,
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!WindowsWindowChrome.enabledOf(context)) return content;
    return Scaffold(
      appBar: appTopBar(context, title: const Text('我的')),
      body: content,
    );
  }

  Widget _buildCard(BuildContext context, {required List<Widget> children}) {
    return Theme(
      data: Theme.of(context).copyWith(
        listTileTheme: ListTileThemeData(
          shape: RoundedRectangleBorder(borderRadius: AppStyle.radius8),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}
