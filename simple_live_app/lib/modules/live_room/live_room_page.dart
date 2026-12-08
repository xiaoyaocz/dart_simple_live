import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'package:simple_live_app/widgets/live_message_content.dart';
import 'dart:io';
import 'package:simple_live_app/modules/live_room/api_danmaku_panel.dart';

import 'package:floating/floating.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:lottie/lottie.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/app/utils/error_message_formatter.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/modules/live_room/player/video_filter_quality.dart';
import 'package:simple_live_app/modules/live_room/quick_live_room_sort.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/desktop_refresh_button.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/keep_alive_wrapper.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/settings/settings_action.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';
import 'package:simple_live_app/widgets/settings/settings_number.dart';
import 'package:simple_live_app/widgets/settings/settings_switch.dart';
import 'package:simple_live_app/widgets/superchat_card.dart';
import 'package:simple_live_app/widgets/similar_game_rooms_sheet.dart';
import 'package:simple_live_core/simple_live_core.dart';

class LiveRoomPage extends StatelessWidget {
  final String? roomTag;
  const LiveRoomPage({super.key, this.roomTag});

  LiveRoomController get controller => Get.find<LiveRoomController>(tag: roomTag);

  @override
  Widget build(BuildContext context) {
    final page = Obx(
      () {
        if (controller.loadError.value) {
          return Scaffold(
            appBar: appTopBar(
              context,
              title: const Text("直播间加载失败"),
            ),
            body: Padding(
              padding: AppStyle.edgeInsetsA12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  LottieBuilder.asset(
                    'assets/lotties/error.json',
                    height: 140,
                    repeat: false,
                  ),
                  const Text(
                    "直播间加载失败",
                    textAlign: TextAlign.center,
                  ),
                  AppStyle.vGap4,
                  Text(
                    formatUserFriendlyError(controller.error ?? "未知错误"),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: AppColors.secondaryText(context)),
                  ),
                  AppStyle.vGap4,
                  Text(
                    "${controller.rxSite.value.id} - ${controller.rxRoomId.value}",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: AppColors.secondaryText(context)),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton.icon(
                        onPressed: controller.copyErrorDetail,
                        icon: const Icon(Remix.file_copy_line),
                        label: const Text("复制信息"),
                      ),
                      TextButton.icon(
                        onPressed: controller.refreshRoom,
                        icon: const Icon(Remix.refresh_line),
                        label: const Text("刷新"),
                      ),
                    ],
                  )
                ],
              ),
            ),
          );
        }
        final fullScreen = controller.fullScreenState.value;
        if (Platform.isWindows) {
          return PopScope(
            canPop: !fullScreen,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop && controller.followDrawerOpen.value) {
                controller.closeFollowDrawer();
                return;
              }
              if (!didPop && fullScreen) controller.exitFull();
            },
            child: buildPageUI(fullScreen: fullScreen),
          );
        }
        if (fullScreen) {
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (e, r) {
              if (controller.followDrawerOpen.value) {
                controller.closeFollowDrawer();
                return;
              }
              controller.exitFull();
            },
            child: Scaffold(
              body: Platform.isAndroid
                  ? Stack(
                      children: [
                        buildMediaPlayer(),
                        Offstage(
                          offstage: true,
                          child: _buildApiDanmakuPanel(fullscreenHost: true),
                        ),
                      ],
                    )
                  : buildMediaPlayer(),
            ),
          );
        } else {
          return buildPageUI();
        }
      },
    );
    if (!Platform.isAndroid) {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        final focusedPage = Focus(
          autofocus: true,
          // Page focus remains active after using the header/chat. The video
          // controls are not always the primary focus owner after a rebuild.
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape &&
                controller.followDrawerOpen.value) {
              controller.closeFollowDrawer();
              FocusManager.instance.primaryFocus?.unfocus();
              return KeyEventResult.handled;
            }
            return controller.officialEditorFocused.value
                ? KeyEventResult.ignored
                : handlePlayerShortcut(
                    event,
                    onRefresh: controller.refreshRoom,
                    onComposeDanmaku: controller.openDanmakuComposer,
                    onFollowKey: controller.followByDoubleQ,
                    onResetFollowKey: controller.resetFollowShortcut,
                    onToggleDanmaku: () => controller.showDanmakuState.toggle(),
                    onToggleFullscreen: () {
                      if (controller.fullScreenState.value) {
                        controller.exitFull();
                      } else {
                        controller.enterFullScreen();
                      }
                    },
                  );
          },
          child: page,
        );
        return Platform.isWindows
            ? DesktopDanmakuShortcut(
                onCompose: controller.openDanmakuComposer,
                isEditing: () => controller.officialEditorFocused.value, child: focusedPage)
            : focusedPage;
      }
      return page;
    }
    return PiPSwitcher(
      floating: controller.pip,
      childWhenDisabled: page,
      childWhenEnabled: buildMediaPlayer(),
    );
  }

  Widget buildPageUI({bool fullScreen = false}) {
    return Builder(
      builder: (context) {
        // 同方向缩放只重新布局，不重新构造整个播放页。
        final orientation = MediaQuery.orientationOf(context);
        return Scaffold(
          appBar: fullScreen
              ? null
              : appTopBar(
                  context,
                  flexibleSpace: Platform.isWindows ||
                          Platform.isLinux ||
                          Platform.isMacOS
                      ? GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTap: controller.restoreDefaultWindowSize,
                          child: const SizedBox.expand(),
                        )
                      : null,
                  title: Obx(
                    () => Text(controller.detail.value?.title ?? "直播间"),
                  ),
                  actions: buildAppbarActions(context),
                ),
          body: Platform.isWindows
              ? buildTabletUI(context,
                  fullScreen: fullScreen,
                  portrait: orientation == Orientation.portrait)
              : orientation == Orientation.portrait
                  ? buildPhoneUI(context)
                  : buildTabletUI(context),
        );
      },
    );
  }

  Widget buildPhoneUI(BuildContext context) {
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final compactKeyboard = Platform.isAndroid &&
        viewInsetsBottom > 0 &&
        MediaQuery.sizeOf(context).height - viewInsetsBottom < 520;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: buildMediaPlayer(),
          ),
          if (!compactKeyboard) buildUserProfile(context),
          buildMessageArea(),
        ],
      ),
    );
  }

  Widget buildTabletUI(BuildContext context,
      {bool fullScreen = false, bool portrait = false}) {
    final phoneLayout = portrait && !fullScreen;
    final video = Expanded(child: buildMediaPlayer());
    final sidebar = phoneLayout ? null : RepaintBoundary(child: Column(children: [
      buildUserProfile(context), buildMessageArea(),
    ]));
    Widget row(bool show, double width) => Row(children: [
      video,
      if (show) SizedBox(width: width, child: sidebar),
    ]);
    final playerRow = Platform.isWindows ? Obx(() {
      final requested = controller.officialEditorVisible.value;
      return LayoutBuilder(builder: (context, constraints) {
        final available = constraints.maxWidth;
        const preferredWidth = 300.0;
        final width = preferredWidth.clamp(0.0, available * 0.85);
        return row(!phoneLayout && ((!fullScreen && !portrait) || requested), width);
      });
    }) : row(!fullScreen && !portrait, 300);
    return Column(
      children: [
        // 保持视频的父子路径不变，切换时仅改变容器约束。
        Flexible(
          flex: phoneLayout ? 0 : 1,
          fit: FlexFit.tight,
          child: LayoutBuilder(
            // 尺寸变化只更新约束，复用视频和聊天子树。
            builder: (context, constraints) => SizedBox(
              height: phoneLayout ? constraints.maxWidth * 9 / 16 : null,
              child: playerRow,
            ),
          ),
        ),
        if (phoneLayout) ...[
          buildUserProfile(context),
          buildMessageArea(),
        ],
      ],
    );
  }

  Widget buildMediaPlayer() {
    var boxFit = BoxFit.contain;
    double? aspectRatio;
    if (AppSettingsController.instance.scaleMode.value == 0) {
      boxFit = BoxFit.contain;
    } else if (AppSettingsController.instance.scaleMode.value == 1) {
      boxFit = BoxFit.fill;
    } else if (AppSettingsController.instance.scaleMode.value == 2) {
      boxFit = BoxFit.cover;
    } else if (AppSettingsController.instance.scaleMode.value == 3) {
      boxFit = BoxFit.contain;
      aspectRatio = 16 / 9;
    } else if (AppSettingsController.instance.scaleMode.value == 4) {
      boxFit = BoxFit.contain;
      aspectRatio = 4 / 3;
    }
    Widget buildVideoWidget() => Video(
          key: controller.globalPlayerKey,
          controller: controller.videoController,
          pauseUponEnteringBackgroundMode:
              AppSettingsController.instance.playerAutoPause.value,
          resumeUponEnteringForegroundMode:
              AppSettingsController.instance.playerAutoPause.value,
          controls: (state) {
            return playerControls(state, controller);
          },
          aspectRatio: aspectRatio,
          fit: boxFit,
          // 移动端外部纹理不能用 mipmap 采样，否则 Impeller 会整屏花屏。
          filterQuality: videoTextureFilterQuality(),
          // 自己实现
          wakelock: false,
        );
    final video = Stack(
      children: [
        Obx(
          () => AnimatedOpacity(
            opacity: controller.routeSwitchFading.value ? 0.85 : 1.0,
            duration: const Duration(milliseconds: 150),
            child: Platform.isWindows
                ? LayoutBuilder(
                    builder: (context, constraints) {
                      controller.updateWindowsVideoViewport(
                        constraints.biggest,
                        MediaQuery.devicePixelRatioOf(context),
                      );
                      return buildVideoWidget();
                    },
                  )
                : buildVideoWidget(),
          ),
        ),
        _RoomCoverOverlay(controller: controller),
        Obx(
          () => Visibility(
            visible: controller.audioOnlyMode.value &&
                !controller.roomOffline.value,
            child: Positioned.fill(
              child: Container(
                color: const Color(0xFF101318),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NetImage(
                      controller.detail.value?.userAvatar ?? "",
                      width: 72,
                      height: 72,
                      borderRadius: 36,
                    ),
                    AppStyle.vGap12,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.headphones,
                          color: Colors.lightBlueAccent,
                          size: 18,
                        ),
                        AppStyle.hGap8,
                        Text(
                          "${controller.detail.value?.userName ?? ''} · 仅音频播放中",
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    AppStyle.vGap12,
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white38),
                      ),
                      onPressed: () {
                        controller.setAudioOnlyMode(false);
                      },
                      icon: const Icon(Icons.videocam_outlined, size: 18),
                      label: const Text("恢复画面"),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Obx(
          () => Visibility(
            visible: controller.roomOffline.value,
            child: const Center(
              child: Text(
                "主播已下播",
                style: TextStyle(fontSize: 16, color: Colors.white),
              ),
            ),
          ),
        ),
        Obx(
          () {
            final msg = controller.errorMsg.value;
            if (msg.isEmpty ||
                controller.roomOffline.value ||
                controller.loadError.value) {
              return const SizedBox.shrink();
            }
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Material(
                  color: const Color(0xCC14171D),
                  borderRadius: AppStyle.radius12,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Colors.white70,
                          size: 28,
                        ),
                        AppStyle.vGap8,
                        Text(
                          msg,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white,
                            height: 1.4,
                          ),
                        ),
                        AppStyle.vGap12,
                        FilledButton.icon(
                          onPressed: controller.refreshRoom,
                          icon: const Icon(Remix.refresh_line, size: 16),
                          label: const Text("刷新重试"),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
    return playerVolumeScrollArea(controller: controller, child: video);
  }

  Widget buildUserProfile(BuildContext context) {
    final palette = ChatPanelPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          top: BorderSide(
            color: palette.divider,
          ),
          bottom: BorderSide(
            color: palette.divider,
          ),
        ),
      ),
      padding: AppStyle.edgeInsetsA8.copyWith(
        left: 12,
        right: 12,
      ),
      child: Obx(
        () => Row(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).dividerColor),
                borderRadius: AppStyle.radius24,
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onSecondaryTapUp: (details) =>
                    showAvatarFollowMenu(context, details.globalPosition),
                child: NetImage(
                  controller.detail.value?.userAvatar ?? "",
                  width: 48,
                  height: 48,
                  borderRadius: 24,
                ),
              ),
            ),
            AppStyle.hGap12,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    controller.detail.value?.userName ?? "",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  AppStyle.vGap4,
                  Row(
                    children: [
                      Image.asset(
                        controller.site.logo,
                        width: 20,
                      ),
                      AppStyle.hGap4,
                      Text(
                        controller.site.name,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.systemNotice,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            AppStyle.hGap12,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Remix.fire_fill,
                  size: 20,
                  color: Colors.orange,
                ),
                AppStyle.hGap4,
                Text(
                  Utils.onlineToString(
                    controller.detail.value?.online ?? 0,
                  ),
                  style: const TextStyle(fontSize: 14),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> showAvatarFollowMenu(BuildContext context, Offset position) async {
    final room = controller;
    final roomId = room.roomId;
    final site = room.site;
    final detail = room.detail.value;
    if (detail == null || room.isClosed) {
      return;
    }
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final wasFollowed = room.followed.value;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'follow',
          enabled: !wasFollowed,
          child: wasFollowed
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: () => Navigator.of(context).pop('unfollow'),
                  child: const SizedBox(
                    width: double.infinity,
                    height: kMinInteractiveDimension,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('已关注'),
                    ),
                  ),
                )
              : const Text('关注'),
        ),
      ],
    );
    // 菜单等待期间切房/刷新后，不把旧头像的操作应用到新房间。
    if (selected == null || room.isClosed || room.roomId != roomId ||
        room.site != site || !identical(room.detail.value, detail)) {
      return;
    }
    if (selected == 'unfollow' && room.followed.value) {
      room.removeFollowUser();
      return;
    }
    if (selected != 'follow' || room.followed.value) return;
    room.followUser();
    if (room.followed.value) {
      SmartDialog.showToast('关注成功', displayTime: const Duration(seconds: 2));
    }
  }
  Widget buildBottomActions(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          top: BorderSide(
            color: Theme.of(context).dividerColor,
          ),
        ),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Row(
        children: [
          Expanded(
            child: Obx(
              () => controller.followed.value
                  ? TextButton.icon(
                      style: TextButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 14),
                      ),
                      onPressed: controller.removeFollowUser,
                      icon: const Icon(Remix.heart_fill),
                      label: const Text("取消关注"),
                    )
                  : TextButton.icon(
                      style: TextButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 14),
                      ),
                      onPressed: controller.followUser,
                      icon: const Icon(Remix.heart_line),
                      label: const Text("关注"),
                    ),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontSize: 14),
              ),
              onPressed: controller.refreshRoom,
              icon: const Icon(Remix.refresh_line),
              label: const Text("刷新"),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontSize: 14),
              ),
              onPressed: controller.share,
              icon: const Icon(Remix.share_line),
              label: const Text("分享"),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildMessageArea() {
    void scrollToLatest() {
      controller.disableAutoScroll.value = false;
      controller.chatScrollToBottom();
      // The composer changes the viewport. A lazy list may refine its extent
      // only after the first jump lays out its final messages.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!controller.isClosed) controller.chatScrollToBottom();
      });
    }

    return Expanded(
      child: DefaultTabController(
        length: controller.site.id == Constant.kBiliBili ? 4 : 3,
        child: Column(
          children: [
            Builder(
              builder: (context) {
                final palette = ChatPanelPalette.of(context);
                return DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.tabBarSurface,
                    border: Border(
                      bottom: BorderSide(color: palette.divider),
                    ),
                  ),
                  child: TabBar(
                    indicatorSize: TabBarIndicatorSize.tab,
                    labelPadding: EdgeInsets.zero,
                    indicatorWeight: 2.0,
                    indicatorColor: palette.tabSelected,
                    labelColor: palette.tabSelected,
                    unselectedLabelColor: palette.tabUnselected,
                    dividerColor: Colors.transparent,
                    tabs: [
                      const Tab(
                        text: "聊天",
                      ),
                      if (controller.site.id == Constant.kBiliBili)
                        Tab(
                          child: Obx(
                            () => Text(
                              controller.superChats.isNotEmpty
                                  ? "SC(${controller.superChats.length})"
                                  : "SC",
                            ),
                          ),
                        ),
                      const Tab(
                        text: "关注",
                      ),
                      const Tab(
                        text: "设置",
                      ),
                    ],
                  ),
                );
              },
            ),
            Expanded(
              child: TabBarView(
                children: [
                  buildOfficialChatArea(
                    Builder(
                      builder: (context) => Obx(() {
                        final settings = AppSettingsController.instance;
                        final chatGap = settings.chatTextGap.value * 2;
                        final fontSize = settings.chatTextSize.value;
                        final bubbleStyle = settings.chatBubbleStyle.value;
                        final renderRevision =
                            controller.chatRenderRevision.value;
                        final isDark =
                            Theme.of(context).brightness == Brightness.dark;
                        final palette = ChatPanelPalette.fromDark(isDark);
                        controller.chatWidgetCache.syncSignature((
                          isDark,
                          fontSize,
                          bubbleStyle,
                          renderRevision,
                        ));
                        final items = controller.messages;
                        final count = items.length;
                        final indexMap = Map<LiveMessage, int>.identity();
                        for (var i = 0; i < count; i++) {
                          indexMap[items[i]] = i;
                        }
                        return Stack(
                          children: [
                            GestureDetector(
                              // 覆盖文字和空白处，双击与“最新”按钮保持相同行为。
                              behavior: HitTestBehavior.opaque,
                              onDoubleTap: scrollToLatest,
                              child: RepaintBoundary(
                                child: ListView.custom(
                                  controller: controller.scrollController,
                                  padding: AppStyle.edgeInsetsA12,
                                  childrenDelegate: SliverChildBuilderDelegate(
                                    (context, i) {
                                      final item = items[i];
                                      final child = controller.chatWidgetCache
                                          .getOrBuild(
                                        item,
                                        () =>
                                            buildCachedInteractiveMessageItem(
                                          item,
                                          isDark: isDark,
                                          fontSize: fontSize,
                                          bubbleStyle: bubbleStyle,
                                        ),
                                      );
                                      return KeyedSubtree(
                                        key: ObjectKey(item),
                                        child: i < count - 1
                                            ? Padding(
                                                padding: EdgeInsets.only(
                                                  bottom: chatGap,
                                                ),
                                                child: child,
                                              )
                                            : child,
                                      );
                                    },
                                    childCount: count,
                                    addAutomaticKeepAlives: false,
                                    findChildIndexCallback: (key) {
                                      if (key is ObjectKey &&
                                          key.value is LiveMessage) {
                                        return indexMap[
                                            key.value as LiveMessage];
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                              ),
                            ),
                            Visibility(
                              visible: controller.disableAutoScroll.value,
                              child: Positioned(
                                right: 12,
                                bottom: 12,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: palette.bubbleFill,
                                    foregroundColor: palette.tabSelected,
                                    side: BorderSide(
                                      color: palette.bubbleBorder,
                                    ),
                                  ),
                                  onPressed: scrollToLatest,
                                  icon: const Icon(Icons.expand_more),
                                  label: const Text("最新"),
                                ),
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ),
                  if (controller.site.id == Constant.kBiliBili)
                    buildSuperChats(),
                  buildFollowList(),
                  buildSettings(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildInteractiveMessageItem(BuildContext context, LiveMessage message) {
    final child = buildMessageItem(context, message);
    if (message.userName == 'LiveSysMessage' ||
        controller.isSelfMessage(message)) {
      return child;
    }
    return _InteractiveChatMessageTile(
      onLongPress: (tileContext) =>
          showChatMessageActions(tileContext, message),
      onSecondaryTapUp: (tileContext, details) => showChatMessageActions(
        tileContext,
        message,
        position: details.globalPosition,
      ),
      child: child,
    );
  }

  Widget buildCachedInteractiveMessageItem(
    LiveMessage message, {
    required bool isDark,
    required double fontSize,
    required bool bubbleStyle,
  }) {
    final child = _buildMessageItemContent(
      message,
      isDark: isDark,
      fontSize: fontSize,
      bubbleStyle: bubbleStyle,
    );
    if (message.userName == 'LiveSysMessage' ||
        controller.isSelfMessage(message)) {
      return child;
    }
    return _InteractiveChatMessageTile(
      onLongPress: (tileContext) =>
          showChatMessageActions(tileContext, message),
      onSecondaryTapUp: (tileContext, details) => showChatMessageActions(
        tileContext,
        message,
        position: details.globalPosition,
      ),
      child: child,
    );
  }

  Future<void> showChatMessageActions(
    BuildContext context,
    LiveMessage message, {
    Offset? position,
  }) async {
    final userName = message.userName.trim();
    final text = message.message.trim();
    if (userName.isEmpty && text.isEmpty) return;

    void handleAction(String action) {
      if (action == 'block_user' && userName.isNotEmpty) {
        AppSettingsController.instance.addShieldUser(userName);
        SmartDialog.showToast('已屏蔽用户：$userName');
      } else if (action == 'copy' && text.isNotEmpty) {
        Utils.copyToClipboard(text);
        SmartDialog.showToast('已复制弹幕');
      } else if (action == 'block_keyword' && text.isNotEmpty) {
        AppSettingsController.instance.addShieldList(text);
        SmartDialog.showToast('已添加到关键词屏蔽');
      }
    }

    if (position != null) {
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox;
      final selected = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(
          overlay.globalToLocal(position) & Size.zero,
          Offset.zero & overlay.size,
        ),
        items: [
          if (userName.isNotEmpty)
            PopupMenuItem(
              value: 'block_user',
              child: Text('屏蔽该用户（$userName）'),
            ),
          if (text.isNotEmpty)
            const PopupMenuItem(
              value: 'copy',
              child: Text('复制弹幕'),
            ),
          if (text.isNotEmpty)
            const PopupMenuItem(
              value: 'block_keyword',
              child: Text('添加到关键词屏蔽'),
            ),
        ],
      );
      if (selected != null) handleAction(selected);
      return;
    }

    showModalBottomSheet(
      context: context,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (userName.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: Text('屏蔽该用户（$userName）'),
                onTap: () {
                  Get.back();
                  handleAction('block_user');
                },
              ),
            if (text.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text('复制弹幕'),
                onTap: () {
                  Get.back();
                  handleAction('copy');
                },
              ),
            if (text.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.block_outlined),
                title: const Text('添加到关键词屏蔽'),
                onTap: () {
                  Get.back();
                  handleAction('block_keyword');
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget buildMessageItem(BuildContext context, LiveMessage message) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Obx(() {
      final size = AppSettingsController.instance.chatTextSize.value;
      final bubbleStyle = AppSettingsController.instance.chatBubbleStyle.value;
      return _buildMessageItemContent(
        message,
        isDark: isDark,
        fontSize: size,
        bubbleStyle: bubbleStyle,
      );
    });
  }

  Widget _buildMessageItemContent(
    LiveMessage message, {
    required bool isDark,
    required double fontSize,
    required bool bubbleStyle,
  }) {
    final palette = ChatPanelPalette.fromDark(isDark);
    if (message.userName == 'LiveSysMessage') {
      final sysStyle = palette.systemStyle(fontSize);
      final data = message.data;
      if (data is Map &&
          data['action'] == 'restore_quality' &&
          controller.canRestoreOriginalQuality) {
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text(message.message, style: sysStyle),
            InkWell(
              onTap: controller.restoreOriginalQuality,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  '恢复原画质',
                  style: TextStyle(
                    fontSize: fontSize,
                    color: palette.actionLink,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ],
        );
      }
      return Text(
        message.message,
        style: sysStyle,
      );
    }
    final isSelf = controller.isSelfMessage(message);
    final content = LiveMessageContent(
      userName: message.userName,
      isSelf: isSelf,
      parts: controller.messageParts(message),
      fontSize: fontSize,
      color: palette.body,
      labelStyle: palette.nicknameStyle(fontSize),
    );
    if (isSelf) return SelfChatHighlight(child: content);
    if (!bubbleStyle) return content;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: Container(
            decoration: BoxDecoration(
              color: palette.bubbleFill,
              border: Border.all(color: palette.bubbleBorder),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(4),
                topRight: Radius.circular(12),
                bottomLeft: Radius.circular(12),
                bottomRight: Radius.circular(12),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: content,
          ),
        ),
      ],
    );
  }

  bool get _supportsDanmakuComposer => Platform.isWindows || Platform.isAndroid;

  Widget _buildApiDanmakuPanel({bool fullscreenHost = false}) {
    return Obx(() {
      final siteId = controller.rxSite.value.id;
      final roomId = controller.rxRoomId.value;
      final detail = controller.detail.value;
      final focus = controller.officialEditorFocusRequest.value;
      final officialHostReady = controller.firstFrameRendered.value;
      if (detail == null) return const SizedBox.shrink();
      bool current() =>
          controller.site.id == siteId &&
          controller.roomId == roomId &&
          !controller.isClosed;
      return ApiDanmakuPanel(
        key: ValueKey(fullscreenHost
            ? 'api-editor-full:$siteId:$roomId:${detail.roomId}'
            : 'api-editor:$siteId:$roomId:${detail.roomId}'),
        siteId: siteId,
        roomId: detail.roomId,
        focusRequest: Platform.isAndroid && !fullscreenHost ? 0 : focus,
        resolveLoginView: controller.resolveDanmakuLoginView,
        isCurrent: current,
        emoticons: () => controller.roomEmoticons,
        roomUri: controller.officialEditorRoomUri,
        confirmationRoomIds: [
          detail.roomId,
          if (detail.danmakuData is DouyinDanmakuArgs)
            (detail.danmakuData as DouyinDanmakuArgs).roomId
        ],
        searchEnvironment: const {'huya', 'douyin'}.contains(siteId)
            ? controller.officialEditorEnvironment
            : null,
        onSelfNameDetected: (name) {
          if (current()) controller.updateOfficialSelfName(name);
        },
        onIdentityDetected: (id, name) {
          if (current()) controller.updateSelfIdentity(id, name);
        },
        onSendResult: Platform.isAndroid
            ? (result) {
                if (!result.sent && result.status != 'closed') {
                  SmartDialog.showToast(result.message);
                }
              }
            : null,
        lazyOfficialHost: Platform.isAndroid,
        isAndroidHost: Platform.isAndroid,
        deferOfficialHost: true,
        officialHostReady: Platform.isAndroid ? false : officialHostReady,
      );
    });
  }

  Widget buildOfficialChatArea(Widget messages) {
    final messageList = Builder(
      builder: (context) => ColoredBox(
        color: ChatPanelPalette.of(context).surface,
        child: messages,
      ),
    );
    if (!_supportsDanmakuComposer) return messageList;
    return Obx(() {
      final detail = controller.detail.value;
      return Column(children: [
        Expanded(child: messageList),
        if (detail != null)
          Builder(
            builder: (context) {
              final palette = ChatPanelPalette.of(context);
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.composerBarSurface,
                  border: Border(
                    top: BorderSide(color: palette.divider),
                  ),
                ),
                child: _buildApiDanmakuPanel(),
              );
            },
          ),
      ]);
    });
  }

  Widget buildSuperChats() {
    return KeepAliveWrapper(
      child: Obx(
        () => ListView.separated(
          padding: AppStyle.edgeInsetsA12,
          itemCount: controller.superChats.length,
          separatorBuilder: (_, i) => AppStyle.vGap12,
          itemBuilder: (_, i) {
            var item = controller.superChats[i];
            return SuperChatCard(
              item,
              onExpire: () {
                controller.removeSuperChats();
              },
            );
          },
        ),
      ),
    );
  }

  Widget buildSettings() {
    return ListView(
      padding: AppStyle.edgeInsetsA12,
      children: [
        Obx(
          () => Visibility(
            visible: controller.autoExitEnable.value,
            child: ListTile(
              leading: const Icon(Icons.timer_outlined),
              visualDensity: VisualDensity.compact,
              title: Text("${parseDuration(controller.countdown.value)}后自动关闭"),
            ),
          ),
        ),
        Padding(
          padding: AppStyle.edgeInsetsA12,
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
                  value:
                      AppSettingsController.instance.chatTextSize.value.toInt(),
                  min: 8,
                  max: 36,
                  onChanged: (e) {
                    AppSettingsController.instance
                        .setChatTextSize(e.toDouble());
                  },
                ),
              ),
              AppStyle.divider,
              Obx(
                () => SettingsNumber(
                  title: "上下间隔",
                  value:
                      AppSettingsController.instance.chatTextGap.value.toInt(),
                  min: 0,
                  max: 12,
                  onChanged: (e) {
                    AppSettingsController.instance.setChatTextGap(e.toDouble());
                  },
                ),
              ),
              AppStyle.divider,
              Obx(
                () => SettingsSwitch(
                  title: "气泡样式",
                  value: AppSettingsController.instance.chatBubbleStyle.value,
                  onChanged: (e) {
                    AppSettingsController.instance.setChatBubbleStyle(e);
                  },
                ),
              ),
              AppStyle.divider,
              Obx(
                () => SettingsSwitch(
                  title: "播放器中显示SC",
                  value:
                      AppSettingsController.instance.playershowSuperChat.value,
                  onChanged: (e) {
                    AppSettingsController.instance.setPlayerShowSuperChat(e);
                  },
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: AppStyle.edgeInsetsA12,
          child: Text(
            "更多设置",
            style: Get.textTheme.titleSmall,
          ),
        ),
        SettingsCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsAction(
                title: "关键词屏蔽",
                onTap: controller.showDanmuShield,
              ),
              AppStyle.divider,
              SettingsAction(
                title: "弹幕设置",
                onTap: controller.showDanmuSettingsSheet,
              ),
              AppStyle.divider,
              SettingsAction(
                title: "定时关闭",
                onTap: controller.showAutoExitSheet,
              ),
              AppStyle.divider,
              SettingsAction(
                title: "画面尺寸",
                onTap: controller.showPlayerSettingsSheet,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget buildFollowList() {
    return Obx(
      () {
        final items = sortQuickLiveRooms(FollowService.instance.liveList.toList(),
            AppSettingsController.instance.siteSort.toList());
        return Stack(
          children: [
            RefreshIndicator(
              onRefresh: () => FollowService.instance.refreshManual(),
              child: ListView.builder(
                itemCount: items.length,
                itemBuilder: (_, i) {
                  var item = items[i];
                  return Obx(
                    () => FollowUserItem(
                      item: item,
                      playing: controller.rxSite.value.id == item.siteId &&
                          controller.rxRoomId.value == item.roomId,
                      onTap: () {
                        controller.resetRoom(
                          Sites.allSites[item.siteId]!,
                          item.roomId,
                        );
                      },
                    ),
                  );
                },
              ),
            ),
            if (Platform.isLinux || Platform.isWindows || Platform.isMacOS)
              Positioned(
                right: 12,
                bottom: 12,
                child: Obx(
                  () => DesktopRefreshButton(
                    refreshing: FollowService.instance.updating.value,
                    onPressed: () => FollowService.instance.refreshManual(),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> buildAppbarActions(BuildContext context) {
    return [
      TextButton.icon(
        onPressed: showSimilarGameRooms,
        icon: const Icon(Icons.sports_esports_outlined),
        label: const Text('同类主播'),
      ),
      IconButton(
        onPressed: () {
          showMore();
        },
        icon: const Icon(Icons.more_horiz),
      ),
    ];
  }

  Future<void> showSimilarGameRooms() async {
    final roomController = controller;
    final detail = roomController.detail.value;
    final site = roomController.site;
    if (detail == null || roomController.isClosed || roomController.similarGameRoomsOpen) return;
    roomController.similarGameRoomsOpen = true;
    bool sameRoom() => !roomController.isClosed && roomController.site == site &&
        roomController.detail.value?.roomId == detail.roomId;
    try {
      final fullCategory = await showModalBottomSheet<LiveSubCategory>(
        context: Get.context!,
        constraints: const BoxConstraints(maxWidth: 640),
        isScrollControlled: true,
        builder: (_) => SimilarGameRoomsSheet(
          site: site.liveSite,
          detail: detail,
          onRoomSelected: (room) {
            if (sameRoom()) roomController.resetRoom(site, room.roomId);
          },
        ),
      );
      if (fullCategory != null && sameRoom()) {
        final wasPlaying = roomController.player.state.playing;
        if (wasPlaying) await roomController.player.pause();
        await Get.toNamed(RoutePath.kCategoryDetail, arguments: [site, fullCategory]);
        if (sameRoom() && wasPlaying) await roomController.player.play();
      }
    } finally {
      roomController.similarGameRoomsOpen = false;
    }
  }
  void showMore() {
    showModalBottomSheet(
      context: Get.context!,
      constraints: const BoxConstraints(
        maxWidth: 600,
      ),
      isScrollControlled: true,
      builder: (_) => Container(
        padding: EdgeInsets.only(
          bottom: AppStyle.bottomBarHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Obx(() => ListTile(
              leading: Icon(controller.followed.value ? Remix.heart_fill : Remix.heart_line),
              title: Text(controller.followed.value ? '取消关注' : '关注主播'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                if (controller.followed.value) {
                  controller.removeFollowUser();
                } else {
                  controller.followUser();
                }
              },
            )),
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text("刷新"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                controller.refreshRoom();
              },
            ),
            ListTile(
              leading: const Icon(Icons.play_circle_outline),
              trailing: const Icon(Icons.chevron_right),
              title: const Text("切换清晰度"),
              onTap: () {
                Get.back();
                controller.showQualitySheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.switch_video_outlined),
              title: const Text("切换线路"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showPlayUrlsSheet();
              },
            ),

            Obx(
              () => ListTile(
                leading: Icon(
                  controller.audioOnlyMode.value
                      ? Icons.videocam_outlined
                      : Icons.headphones_outlined,
                ),
                title: Text(
                  controller.audioOnlyMode.value ? "退出纯音频模式" : "纯音频听播模式",
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Get.back();
                  controller.toggleAudioOnlyMode();
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.aspect_ratio_outlined),
              title: const Text("画面尺寸"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showPlayerSettingsSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text("截图"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                controller.saveScreenshot();
              },
            ),
            Visibility(
              visible: Platform.isAndroid,
              child: ListTile(
                leading: const Icon(Icons.picture_in_picture),
                title: const Text("小窗播放"),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Get.back();
                  controller.enablePIP();
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text("定时关闭"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showAutoExitSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_sharp),
              title: const Text("分享直播间"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.share();
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text("复制链接"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.copyUrl();
              },
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text("APP中打开"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.openNaviteAPP();
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text("播放信息"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showDebugInfo();
              },
            ),
          ],
        ),
      ),
    );
  }

  String parseDuration(int sec) {
    // 转为时分秒
    var h = sec ~/ 3600;
    var m = (sec % 3600) ~/ 60;
    var s = sec % 60;
    if (h > 0) {
      return "${h.toString().padLeft(2, '0')}小时${m.toString().padLeft(2, '0')}分钟${s.toString().padLeft(2, '0')}秒";
    }
    if (m > 0) {
      return "${m.toString().padLeft(2, '0')}分钟${s.toString().padLeft(2, '0')}秒";
    }
    return "${s.toString().padLeft(2, '0')}秒";
  }
}

class _InteractiveChatMessageTile extends StatelessWidget {
  const _InteractiveChatMessageTile({
    required this.onLongPress,
    required this.onSecondaryTapUp,
    required this.child,
  });

  final void Function(BuildContext context) onLongPress;
  final void Function(BuildContext context, TapUpDetails details)
      onSecondaryTapUp;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => onLongPress(context),
      onSecondaryTapUp: (details) => onSecondaryTapUp(context, details),
      child: child,
    );
  }
}

class _RoomCoverOverlay extends StatefulWidget {
  const _RoomCoverOverlay({required this.controller});

  final LiveRoomController controller;

  @override
  State<_RoomCoverOverlay> createState() => _RoomCoverOverlayState();
}

class _RoomCoverOverlayState extends State<_RoomCoverOverlay> {
  bool _fadedOut = false;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final cover = widget.controller.displayCover;
      final showCover = cover.isNotEmpty &&
          !widget.controller.firstFrameRendered.value &&
          !widget.controller.hasPlayed.value &&
          !widget.controller.roomOffline.value &&
          !widget.controller.audioOnlyMode.value &&
          !widget.controller.showControlsState.value;
      if (showCover && _fadedOut) {
        _fadedOut = false;
      }
      if (cover.isEmpty || (!showCover && _fadedOut)) {
        return const SizedBox.shrink();
      }
      return Positioned.fill(
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: showCover ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            onEnd: () {
              if (!mounted) return;
              final stillHidden = widget.controller.firstFrameRendered.value ||
                  widget.controller.hasPlayed.value ||
                  widget.controller.roomOffline.value ||
                  widget.controller.audioOnlyMode.value ||
                  widget.controller.showControlsState.value;
              if (stillHidden && !_fadedOut) {
                setState(() => _fadedOut = true);
              }
            },
            child: NetImage(
              cover,
              fit: BoxFit.cover,
              resizeToWidth: true,
            ),
          ),
        ),
      );
    });
  }
}
