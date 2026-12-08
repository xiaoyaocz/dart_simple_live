import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/multi_view/multi_view_controller.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/desktop_window_mode.dart';

/// 桌面端通过鼠标后侧键或 Esc 退出播放器全屏/小窗时，统一走对应控制器的退出路径，
/// 确保布局切换、状态同步、弹幕重挂与窗口恢复与单击退出全屏按钮完全一致。
Future<bool> exitDesktopPlayerFullScreen({
  bool? isDesktop,
  bool? hasPopupRoute,
  String? currentRoute,
  Map<String, String?>? parameters,
  Future<bool> Function()? isWindowFullScreen,
  Future<void> Function(bool)? setWindowFullScreen,
}) async {
  final desktop = isDesktop ?? (!Platform.isAndroid && !Platform.isIOS);
  if (!desktop) return false;

  final popupOpen = hasPopupRoute ?? (Get.rawRoute is PopupRoute);
  if (popupOpen) return false;

  final route = currentRoute ?? Get.currentRoute;
  final routeUri = Uri.tryParse(route);
  final routePath = routeUri?.path ?? route.split('?').first;
  final params = parameters ?? Get.parameters;

  final queryFullScreen = isWindowFullScreen ?? DesktopWindowMode.isFullScreen;
  final applyFullScreen = setWindowFullScreen ?? DesktopWindowMode.setFullScreen;

  LiveRoomController? findLiveRoomController() {
    if (routePath != RoutePath.kLiveRoomDetail) return null;
    final fromParams = params['instance'];
    final tag = (fromParams != null && fromParams.isNotEmpty)
        ? fromParams
        : routeUri?.queryParameters['instance'];
    if (tag != null &&
        tag.isNotEmpty &&
        Get.isRegistered<LiveRoomController>(tag: tag)) {
      return Get.find<LiveRoomController>(tag: tag);
    }
    if (Get.isRegistered<LiveRoomController>()) {
      return Get.find<LiveRoomController>();
    }
    return null;
  }

  final liveRoom = findLiveRoomController();
  if (liveRoom != null) {
    if (liveRoom.isChangingFullScreen) return true;
    if (liveRoom.smallWindowState.value || liveRoom.fullScreenState.value) {
      await liveRoom.exitFull();
      return true;
    }
    if (await queryFullScreen()) {
      await liveRoom.exitFull();
      if (await queryFullScreen()) {
        await applyFullScreen(false);
      }
      return true;
    }
    return false;
  }

  if (routePath == RoutePath.kMultiView &&
      Get.isRegistered<MultiViewController>()) {
    final multiView = Get.find<MultiViewController>();
    if (multiView.fullScreen.value || await queryFullScreen()) {
      await multiView.exitFullScreen();
      return true;
    }
    return false;
  }

  if (!await queryFullScreen()) return false;
  await applyFullScreen(false);
  return true;
}
