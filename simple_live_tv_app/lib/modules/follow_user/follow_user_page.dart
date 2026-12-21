import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_sort.dart';
import 'package:simple_live_tv_app/services/current_room_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/services/native_key_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/card/anchor_card.dart';

class FollowUserPage extends StatefulWidget {
  const FollowUserPage({super.key});

  @override
  State<FollowUserPage> createState() => _FollowUserPageState();
}

class _FollowUserPageState extends State<FollowUserPage> {
  final ScrollController _scrollController = ScrollController();
  final Map<String, AppFocusNode> _focusNodes = <String, AppFocusNode>{};
  final AppFocusNode _pageFocusNode = AppFocusNode();

  /// 长按方向键翻页的计时：边缘卡片按下时启动，到时翻页；松开即取消
  Timer? _pageTurnTimer;

  /// 一次长按只翻一页的闩：翻页后吞掉同一轮长按的后续 repeat，松开复位
  bool _pageTurnLatch = false;

  /// Android 原生长按订阅：替代 Timer，跨盒子一致
  StreamSubscription<int>? _nativeLongPressSub;

  /// 上一次触发封面补齐的发布修订号：避免每次重建都发起网络请求
  int _lastPreviewRevision = -1;

  @override
  void initState() {
    super.initState();
    if (NativeKeyService.instance.supported) {
      _nativeLongPressSub = NativeKeyService.instance.onLongPress.listen(
        _handleNativeLongPress,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_enterPage());
    });
  }

  @override
  void dispose() {
    _nativeLongPressSub?.cancel();
    _pageTurnTimer?.cancel();
    _scrollController.dispose();
    _pageFocusNode.dispose();
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _focusNodes.clear();
    super.dispose();
  }

  Future<void> _enterPage() async {
    await FollowUserService.instance.onFollowPageEntered();
    _focusCurrentRoom();
  }

  AppFocusNode _focusNodeFor(String key) {
    return _focusNodes.putIfAbsent(key, AppFocusNode.new);
  }

  _TvFollowLayoutSpec _layoutSpec() {
    final style = AppSettingsController.instance.followDisplayStyle.value;
    final showLiveCover =
        AppSettingsController.instance.followShowLiveCover.value;
    if (style == "compact") {
      return _TvFollowLayoutSpec(
        displayStyle: AnchorCardDisplayStyle.compact,
        crossAxisCount: 4,
        mainAxisExtent: showLiveCover ? 178.w : 118.w,
        mainAxisSpacing: showLiveCover ? 20.w : 16.w,
        crossAxisSpacing: 24.w,
      );
    }
    if (style == "card") {
      return _TvFollowLayoutSpec(
        displayStyle: AnchorCardDisplayStyle.card,
        crossAxisCount: 2,
        // 卡片内容高度接近固定值，留足余量，避免设备字体缩放导致底部被裁切
        mainAxisExtent: showLiveCover ? 300.w : 268.w,
        mainAxisSpacing: 24.w,
        crossAxisSpacing: 28.w,
      );
    }
    return _TvFollowLayoutSpec(
      displayStyle: AnchorCardDisplayStyle.defaultList,
      crossAxisCount: 3,
      mainAxisExtent: showLiveCover ? 210.w : 140.w,
      mainAxisSpacing: showLiveCover ? 24.w : 18.w,
      crossAxisSpacing: 28.w,
    );
  }

  void _focusCurrentRoom() {
    final currentKey = CurrentRoomService.instance.currentKey;
    if (currentKey.isEmpty) {
      return;
    }
    final layout = _layoutSpec();
    final index = FollowUserService.instance.list
        .indexWhere((item) => "${item.siteId}_${item.roomId}" == currentKey);
    if (index < 0) {
      return;
    }
    final row = index ~/ layout.crossAxisCount;
    final targetOffset = row * (layout.mainAxisExtent + layout.mainAxisSpacing);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(
        targetOffset.clamp(0.0, _scrollController.position.maxScrollExtent),
      );
    }
    final item = FollowUserService.instance.list[index];
    _focusNodeFor(item.id).requestFocus();
  }

  /// 关注页快捷键（Discussion #180）：
  /// - 遥控器方向键：焦点在边缘卡片（第一个/最后一个）时长按翻上/下一页，
  ///   短按不移动；中间卡片方向键保持默认焦点移动，不会误触翻页；
  /// - 遥控器确认键：长按刷新当前页（卡片 onLongSelect 传入），短按进直播间；
  /// - 菜单键（contextMenu）：有独立菜单键的设备直接刷新；
  /// - 键鼠：PageUp/PageDown、Alt+左右方向键翻页（保留原有路径）。
  /// Android 长按由原生系统判定（不依赖 Flutter 事件序列），桌面端回退 Timer。
  /// 快捷键仅注册在关注页，不影响其他页面。
  KeyEventResult _handleShortcutKey(FocusNode node, KeyEvent event) {
    final service = FollowUserService.instance;
    final key = event.logicalKey;
    final isHorizontal = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;

    if (event is KeyUpEvent) {
      if (isHorizontal) {
        _cancelPageTurn();
      }
      return KeyEventResult.ignored;
    }

    // 菜单键刷新当前页：Android KEYCODE_MENU 与桌面菜单键均映射 contextMenu，
    // 不依赖分页开关，与底部"刷新当前页"按钮同源
    if (event is KeyDownEvent && key == LogicalKeyboardKey.contextMenu) {
      service.refreshCurrentPageStatus();
      return KeyEventResult.handled;
    }

    // 焦点在页面空白节点时确认键直接刷新（进页瞬间焦点尚未落到卡片的兜底）
    if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) &&
        FocusManager.instance.primaryFocus == _pageFocusNode) {
      service.refreshCurrentPageStatus();
      return KeyEventResult.handled;
    }

    if (!service.paginationEnabled.value) {
      return KeyEventResult.ignored;
    }

    // 键鼠翻页：PageUp/PageDown、Alt+方向键
    if (event is KeyDownEvent) {
      final altPressed = HardwareKeyboard.instance.isAltPressed;
      if (key == LogicalKeyboardKey.pageDown ||
          (altPressed && key == LogicalKeyboardKey.arrowRight)) {
        _turnPage(next: true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.pageUp ||
          (altPressed && key == LogicalKeyboardKey.arrowLeft)) {
        _turnPage(next: false);
        return KeyEventResult.handled;
      }
    }

    // 遥控器长按方向键翻页：仅边缘卡片生效
    if (isHorizontal) {
      if (NativeKeyService.instance.supported) {
        // Android 长按由原生 channel 判定；边缘卡片吞掉 DOWN 以保持焦点，
        // 非边缘保持 ignored，让默认焦点移动正常工作
        if (event is KeyDownEvent && _pageTurnArmedFor(key)) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) {
        if (_pageTurnArmedFor(key)) {
          _startPageTurnTimer(key);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      // 桌面 Timer 路径：计时期间（含已翻页）持续吞掉 repeat，保证一次长按只翻一页
      if (event is KeyRepeatEvent &&
          (_pageTurnTimer != null || _pageTurnLatch)) {
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// 原生系统长按回调：方向键在边缘卡片时翻页，其余长按忽略
  void _handleNativeLongPress(int keyCode) {
    final LogicalKeyboardKey logicalKey;
    if (NativeKeyService.isLeftKeyCode(keyCode)) {
      logicalKey = LogicalKeyboardKey.arrowLeft;
    } else if (NativeKeyService.isRightKeyCode(keyCode)) {
      logicalKey = LogicalKeyboardKey.arrowRight;
    } else {
      return;
    }
    if (_pageTurnArmedFor(logicalKey)) {
      _turnPage(next: logicalKey == LogicalKeyboardKey.arrowRight);
    }
  }

  /// 当前方向键是否处于可翻页边缘：右键需焦点在最后一个卡片，左键需在第一个
  bool _pageTurnArmedFor(LogicalKeyboardKey key) {
    final focusedIndex = _focusedCardIndex();
    if (focusedIndex == null) {
      return false;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return focusedIndex >= FollowUserService.instance.list.length - 1;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      return focusedIndex <= 0;
    }
    return false;
  }

  /// 启动长按翻页计时：到时翻页并置闩，同一轮长按不再重复触发
  void _startPageTurnTimer(LogicalKeyboardKey key) {
    _pageTurnTimer = Timer(kLongPressTimeout, () {
      _pageTurnTimer = null;
      _pageTurnLatch = true;
      _turnPage(next: key == LogicalKeyboardKey.arrowRight);
    });
  }

  /// 松开方向键：取消计时并复位闩
  void _cancelPageTurn() {
    _pageTurnTimer?.cancel();
    _pageTurnTimer = null;
    _pageTurnLatch = false;
  }

  /// 当前获得焦点的网格卡片在当前分页中的下标；焦点不在卡片上时返回 null
  int? _focusedCardIndex() {
    String? focusedId;
    for (final entry in _focusNodes.entries) {
      if (entry.value.hasFocus) {
        focusedId = entry.key;
        break;
      }
    }
    if (focusedId == null) {
      return null;
    }
    return FollowUserService.instance.list
        .indexWhere((item) => item.id == focusedId);
  }

  /// 翻页并把焦点带回新页：保持用户所在列、落在第一行，网格滚回顶部。
  /// 原有键鼠翻页不带焦点恢复，翻页后焦点会掉到页面空白处，遥控器无法继续浏览。
  /// 已在边界页时保持原状，不移动焦点。
  void _turnPage({required bool next}) {
    final service = FollowUserService.instance;
    final pageBefore = service.currentDisplayPage.value;
    final layout = _layoutSpec();
    final focusedIndex = _focusedCardIndex() ?? -1;
    final restoreColumn =
        focusedIndex >= 0 ? focusedIndex % layout.crossAxisCount : 0;
    if (next) {
      service.goToNextPage();
    } else {
      service.goToPreviousPage();
    }
    if (service.currentDisplayPage.value == pageBefore) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final list = service.list;
      if (list.isEmpty) {
        return;
      }
      if (_scrollController.hasClients && _scrollController.offset != 0) {
        _scrollController.jumpTo(0);
      }
      final targetIndex = restoreColumn.clamp(0, list.length - 1).toInt();
      _focusNodeFor(list[targetIndex].id).requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Focus(
        autofocus: true,
        focusNode: _pageFocusNode,
        onKeyEvent: _handleShortcutKey,
        child: Column(
          children: [
            AppStyle.vGap32,
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AppStyle.hGap48,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.arrow_back,
                  text: "返回",
                  autofocus: true,
                  onTap: Get.back,
                ),
                AppStyle.hGap24,
                Text(
                  "我的关注",
                  style: AppStyle.titleStyleWhite.copyWith(
                    fontSize: 36.w,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                AppStyle.hGap24,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.search,
                  text: "搜索",
                  onTap: _showSearchDialog,
                ),
                AppStyle.hGap16,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.tune,
                  text: "显示/筛选",
                  onTap: _showDisplayDialog,
                ),
                AppStyle.hGap16,
                Obx(() {
                  final service = FollowUserService.instance;
                  return HighlightButton(
                    focusNode: AppFocusNode(),
                    iconData: Icons.sort,
                    text: service.sortType.value.label,
                    onTap: _showSortDialog,
                  );
                }),
                AppStyle.hGap16,
                Obx(() {
                  final service = FollowUserService.instance;
                  return HighlightButton(
                    focusNode: AppFocusNode(),
                    iconData:
                        service.batchMode.value ? Icons.close : Icons.checklist,
                    text: service.batchMode.value ? "退出多选" : "多选",
                    onTap: () {
                      if (service.batchMode.value) {
                        service.exitBatchMode();
                      } else {
                        service.enterBatchMode();
                      }
                    },
                  );
                }),
                AppStyle.hGap16,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.label_outline,
                  text: "标签",
                  onTap: _showTagDialog,
                ),
                const Spacer(),
                Obx(
                  () => HighlightButton(
                    focusNode: AppFocusNode(),
                    iconData: Icons.sync,
                    text: FollowUserService.instance.refreshTagLabel,
                    onTap: FollowUserService.instance.refreshAllStatus,
                  ),
                ),
                AppStyle.hGap24,
                AppStyle.hGap48,
              ],
            ),
            Obx(() => _buildActiveFilterBar()),
            Obx(() => _buildRefreshProgress()),
            AppStyle.vGap24,
            Expanded(
              child: Stack(
                children: [
                  Obx(() {
                    // 订阅发布修订号；取不可变快照供 GridView 使用
                    final revision =
                        FollowUserService.instance.dataRevision.value;
                    final layout = _layoutSpec();
                    final items =
                        FollowUserService.instance.list.toList(growable: false);
                    if (AppSettingsController
                            .instance.followShowLiveCover.value &&
                        !FollowUserService.instance.updating.value &&
                        revision != _lastPreviewRevision) {
                      _lastPreviewRevision = revision;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        unawaited(
                          FollowUserService.instance
                              .refreshVisiblePreviews(items),
                        );
                      });
                    }
                    return GridView.builder(
                      controller: _scrollController,
                      primary: false,
                      cacheExtent: 1200.w,
                      padding: EdgeInsets.only(
                        left: 48.w,
                        right: 48.w,
                        bottom: FollowUserService.instance.batchMode.value
                            ? 150.w
                            : FollowUserService.instance.paginationEnabled.value
                                ? 120.w
                                : 24.w,
                      ),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: layout.crossAxisCount,
                        crossAxisSpacing: layout.crossAxisSpacing,
                        mainAxisSpacing: layout.mainAxisSpacing,
                        mainAxisExtent: layout.mainAxisExtent,
                      ),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i];
                        final isCurrent = "${item.siteId}_${item.roomId}" ==
                            CurrentRoomService.instance.currentKey;
                        final service = FollowUserService.instance;
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            AnchorCard(
                              face: item.face,
                              name: item.userName,
                              roomTitle: item.roomTitle,
                              roomCover: item.roomCover,
                              siteId: item.siteId,
                              liveStatus: item.liveStatus.value,
                              roomId: item.roomId,
                              playing: isCurrent,
                              showLiveCover: AppSettingsController
                                  .instance.followShowLiveCover.value,
                              displayStyle: layout.displayStyle,
                              autofocus: isCurrent,
                              focusNode: _focusNodeFor(item.id),
                              onLongSelect: () {
                                if (service.batchMode.value) {
                                  service.toggleSelected(item.id);
                                } else {
                                  service.refreshCurrentPageStatus();
                                }
                              },
                              onTap: () async {
                                if (service.batchMode.value) {
                                  service.toggleSelected(item.id);
                                  return;
                                }
                                final resolved = await service
                                    .resolveFollowBeforeEnter(item);
                                final site = Sites.allSites[resolved.siteId];
                                if (site == null) {
                                  return;
                                }
                                AppNavigator.toLiveRoomDetail(
                                  site: site,
                                  roomId: resolved.roomId,
                                );
                              },
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Obx(() {
                                  if (!service.batchMode.value) {
                                    return const SizedBox.shrink();
                                  }
                                  final selected = service.selectedFollowIds
                                      .contains(item.id);
                                  return Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Positioned(
                                        top: 12.w,
                                        right: 12.w,
                                        child: Icon(
                                          selected
                                              ? Icons.check_circle
                                              : Icons.radio_button_unchecked,
                                          color: selected
                                              ? Colors.lightGreenAccent
                                              : Colors.white70,
                                          size: 44.w,
                                        ),
                                      ),
                                      if (selected)
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: AppStyle.radius16,
                                            border: Border.all(
                                              color: Colors.lightGreenAccent,
                                              width: 4.w,
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                }),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  }),
                  Obx(() {
                    final service = FollowUserService.instance;
                    if (service.batchMode.value) {
                      return Positioned(
                        left: 48.w,
                        right: 48.w,
                        bottom: 24.w,
                        child: _buildBatchActionBar(),
                      );
                    }
                    return service.paginationEnabled.value
                        ? Positioned(
                            left: 48.w,
                            right: 48.w,
                            bottom: 24.w,
                            child: _buildFloatingPaginationBar(),
                          )
                        : const SizedBox.shrink();
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveFilterBar() {
    final settings = AppSettingsController.instance;
    final service = FollowUserService.instance;
    final labels = <String>[
      "样式：${_displayStyleLabel(settings.followDisplayStyle.value)}",
      "排序：${service.sortType.value.label}${service.sortDescending.value ? " ↓" : " ↑"}",
      if (FollowUserService.instance.selectedTagName.value !=
          FollowUserService.allTagName)
        "标签：${FollowUserService.instance.selectedTagName.value}",
      if (settings.followOnlyLive.value) "仅显示开播",
      if (settings.followRefreshOnEnter.value) "进页刷新",
      if (FollowUserService.instance.searchKeyword.value.isNotEmpty)
        "搜索：${FollowUserService.instance.searchKeyword.value}",
    ];
    if (labels.length == 1 &&
        labels.first ==
            "样式：${_displayStyleLabel(settings.followDisplayStyle.value)}") {
      return Padding(
        padding: EdgeInsets.only(top: 16.w, left: 48.w, right: 48.w),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            labels.first,
            style: AppStyle.subTextStyleWhite,
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(top: 16.w, left: 48.w, right: 48.w),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 10.w,
          runSpacing: 10.w,
          children: labels
              .map(
                (label) => Container(
                  padding:
                      EdgeInsets.symmetric(horizontal: 14.w, vertical: 8.w),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Text(label, style: AppStyle.subTextStyleWhite),
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  String _displayStyleLabel(String value) {
    switch (value) {
      case "compact":
        return "紧凑";
      case "card":
        return "卡片";
      default:
        return "默认";
    }
  }

  Future<void> _showSearchDialog() async {
    final result = await Utils.showEditTextDialog(
      FollowUserService.instance.searchKeyword.value,
      title: "搜索主播",
      hintText: "只按主播名字本地搜索",
      confirm: "搜索",
      validate: (_) => true,
    );
    if (result == null) {
      return;
    }
    FollowUserService.instance.setSearchKeyword(result);
  }

  void _showTagDialog() {
    Utils.showSystemRightDialog(
      width: 760.w,
      child: Obx(
        () => ListView(
          padding: AppStyle.edgeInsetsA24,
          children: [
            Text("关注标签", style: AppStyle.titleStyleWhite),
            AppStyle.vGap24,
            Wrap(
              spacing: 16.w,
              runSpacing: 16.w,
              children: FollowUserService.instance.tagOptions
                  .map(
                    (tag) => HighlightButton(
                      focusNode: AppFocusNode(),
                      iconData: tag == FollowUserService.allTagName
                          ? Icons.all_inclusive
                          : Icons.label_outline,
                      text: tag,
                      selected:
                          FollowUserService.instance.selectedTagName.value ==
                              tag,
                      onTap: () {
                        FollowUserService.instance.setSelectedTagName(tag);
                        Get.back();
                      },
                    ),
                  )
                  .toList(),
            ),
            AppStyle.vGap24,
            Text("标签管理",
                style: AppStyle.titleStyleWhite.copyWith(fontSize: 26.w)),
            AppStyle.vGap16,
            Wrap(
              spacing: 16.w,
              runSpacing: 16.w,
              children: [
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.add,
                  text: "新增标签",
                  onTap: _showAddTagDialog,
                ),
              ],
            ),
            AppStyle.vGap16,
            ...FollowUserService.instance.followTagList
                .map((tag) => _buildTagManageRow(tag))
                .toList(),
          ],
        ),
      ),
    );
  }

  Widget _buildTagManageRow(FollowUserTag tag) {
    return Padding(
      padding: EdgeInsets.only(bottom: 12.w),
      child: Row(
        children: [
          Expanded(
            child: Text(
              "${tag.tag}（${tag.userId.length}）",
              style: AppStyle.textStyleWhite,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          HighlightButton(
            focusNode: AppFocusNode(),
            iconData: Icons.playlist_add,
            text: "添加关注",
            onTap: () => _showFollowPickerForTag(tag),
          ),
          AppStyle.hGap12,
          HighlightButton(
            focusNode: AppFocusNode(),
            iconData: Icons.edit,
            text: "改名",
            onTap: () => _showRenameTagDialog(tag),
          ),
          AppStyle.hGap12,
          HighlightButton(
            focusNode: AppFocusNode(),
            iconData: Icons.delete_outline,
            text: "删除",
            onTap: () => _showDeleteTagDialog(tag),
          ),
        ],
      ),
    );
  }

  /// 批量把已有关注加入标签：多选关注后一次性加入
  Future<void> _showFollowPickerForTag(FollowUserTag tag) async {
    final memberIds = tag.userId.toSet();
    final candidates = FollowUserService.instance.allList
        .where((item) => !memberIds.contains(item.id))
        .toList();
    if (candidates.isEmpty) {
      SmartDialog.showToast("该标签已包含全部关注");
      return;
    }
    final selected = <String>{};
    var keyword = "";
    var visibleCandidates = candidates;
    await Utils.showSystemRightDialog(
      width: 760.w,
      child: StatefulBuilder(
        builder: (context, setState) {
          final header = <Widget>[
            Text("添加关注到「${tag.tag}」", style: AppStyle.titleStyleWhite),
            AppStyle.vGap16,
            Text(
              "点按选择或取消，可多选（已在该标签内的不会显示）",
              style: AppStyle.subTextStyleWhite,
            ),
            AppStyle.vGap16,
            Wrap(
              spacing: 12.w,
              runSpacing: 12.w,
              children: [
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.search,
                  text: keyword.isEmpty ? "搜索" : "搜索：$keyword",
                  onTap: () async {
                    final result = await Utils.showEditTextDialog(
                      keyword,
                      title: "搜索主播",
                      hintText: "按主播名过滤当前候选",
                      confirm: "搜索",
                      validate: (_) => true,
                    );
                    if (result != null) {
                      final trimmed = result.trim();
                      final lowered = trimmed.toLowerCase();
                      final nextVisible = lowered.isEmpty
                          ? candidates
                          : candidates
                              .where(
                                (item) => item.userName
                                    .toLowerCase()
                                    .contains(lowered),
                              )
                              .toList();
                      setState(() {
                        keyword = trimmed;
                        visibleCandidates = nextVisible;
                      });
                    }
                  },
                ),
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.select_all,
                  text: "全选结果",
                  onTap: () => setState(() {
                    for (final item in visibleCandidates) {
                      selected.add(item.id);
                    }
                  }),
                ),
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.swap_horiz,
                  text: "反选结果",
                  onTap: () => setState(() {
                    for (final item in visibleCandidates) {
                      if (!selected.remove(item.id)) {
                        selected.add(item.id);
                      }
                    }
                  }),
                ),
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.clear,
                  text: "清空已选",
                  onTap: () => setState(selected.clear),
                ),
              ],
            ),
            AppStyle.vGap16,
            if (visibleCandidates.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 24.w),
                child: Text(
                  keyword.isEmpty ? "没有可添加的关注" : "没有匹配的主播",
                  style: AppStyle.subTextStyleWhite,
                ),
              ),
          ];
          final footer = <Widget>[
            AppStyle.vGap24,
            Row(
              children: [
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.check,
                  text: "加入(${selected.length})",
                  onTap: selected.isEmpty
                      ? null
                      : () async {
                          final added =
                              await FollowUserService.instance.moveFollowsToTag(
                            selected.toList(),
                            tag,
                          );
                          SmartDialog.showToast(
                            "已添加 $added 个关注到「${tag.tag}」",
                          );
                          Get.back();
                          Get.back();
                          _showTagDialog();
                        },
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.close,
                  text: "取消",
                  onTap: () => Get.back(),
                ),
              ],
            ),
          ];
          final itemCount =
              header.length + visibleCandidates.length + footer.length;
          return ListView.builder(
            padding: AppStyle.edgeInsetsA24,
            itemCount: itemCount,
            itemBuilder: (context, index) {
              if (index < header.length) {
                return header[index];
              }
              final itemIndex = index - header.length;
              if (itemIndex < visibleCandidates.length) {
                final item = visibleCandidates[itemIndex];
                return Padding(
                  padding: EdgeInsets.only(bottom: 12.w),
                  child: HighlightButton(
                    focusNode: AppFocusNode(),
                    iconData: selected.contains(item.id)
                        ? Icons.check_box
                        : Icons.check_box_outline_blank,
                    text: item.userName,
                    selected: selected.contains(item.id),
                    onTap: () {
                      setState(() {
                        if (!selected.remove(item.id)) {
                          selected.add(item.id);
                        }
                      });
                    },
                  ),
                );
              }
              return footer[itemIndex - visibleCandidates.length];
            },
          );
        },
      ),
    );
  }

  Future<void> _showAddTagDialog({Set<String>? assignFollowIds}) async {
    final result = await Utils.showEditTextDialog(
      "",
      title: assignFollowIds == null ? "新增标签" : "新建标签并加入所选",
      hintText: "最多${DBService.followTagMaxLength}个字符",
      confirm: assignFollowIds == null ? "添加" : "创建并加入",
      validate: (e) =>
          e.trim().isNotEmpty &&
          e.trim().length <= DBService.followTagMaxLength,
    );
    if (result == null) {
      return;
    }
    final service = FollowUserService.instance;
    final name = result.trim();
    final success = await service.addTag(name);
    if (!success || assignFollowIds == null || assignFollowIds.isEmpty) {
      return;
    }
    for (final tag in service.followTagList) {
      if (tag.tag == name) {
        await service.addFollowsToTag(assignFollowIds, tag.id);
        break;
      }
    }
  }

  Future<void> _showRenameTagDialog(FollowUserTag tag) async {
    final result = await Utils.showEditTextDialog(
      tag.tag,
      title: "修改标签名",
      hintText: "最多${DBService.followTagMaxLength}个字符",
      confirm: "确定",
      validate: (e) => e.trim().length <= DBService.followTagMaxLength,
    );
    if (result == null) {
      return;
    }
    await FollowUserService.instance.renameTag(tag, result);
    Get.back();
    _showTagDialog();
  }

  Future<void> _showDeleteTagDialog(FollowUserTag tag) async {
    final result = await Utils.showAlertDialog(
      "确定删除标签“${tag.tag}”吗？\n只会删除标签关系，不会取消关注；仍有其他标签的主播会保留剩余标签。",
      title: "删除标签",
    );
    if (!result) {
      return;
    }
    await FollowUserService.instance.deleteTag(tag);
    Get.back();
    _showTagDialog();
  }

  void _showDisplayDialog() {
    Utils.showSystemRightDialog(
      width: 760.w,
      child: Obx(
        () => ListView(
          padding: AppStyle.edgeInsetsA24,
          children: [
            Text("显示与筛选", style: AppStyle.titleStyleWhite),
            AppStyle.vGap24,
            Text(
              "显示样式",
              style: AppStyle.titleStyleWhite.copyWith(fontSize: 26.w),
            ),
            AppStyle.vGap16,
            Wrap(
              spacing: 16.w,
              runSpacing: 16.w,
              children: [
                _buildStyleButton("default", "默认"),
                _buildStyleButton("compact", "紧凑"),
                _buildStyleButton("card", "卡片"),
              ],
            ),
            AppStyle.vGap32,
            Text(
              "直播封面",
              style: AppStyle.titleStyleWhite.copyWith(fontSize: 26.w),
            ),
            AppStyle.vGap16,
            _buildToggleButton(
              label: AppSettingsController.instance.followShowLiveCover.value
                  ? "展示直播封面：开"
                  : "展示直播封面：关",
              onTap: () {
                FollowUserService.instance.setShowLiveCover(
                  !AppSettingsController.instance.followShowLiveCover.value,
                );
              },
            ),
            AppStyle.vGap32,
            Text(
              "筛选",
              style: AppStyle.titleStyleWhite.copyWith(fontSize: 26.w),
            ),
            AppStyle.vGap16,
            _buildToggleButton(
              label: AppSettingsController.instance.followOnlyLive.value
                  ? "仅显示开播：开"
                  : "仅显示开播：关",
              onTap: () {
                FollowUserService.instance.setOnlyLive(
                  !AppSettingsController.instance.followOnlyLive.value,
                );
              },
            ),
            AppStyle.vGap16,
            _buildToggleButton(
              label: FollowUserService.instance.searchKeyword.value.isEmpty
                  ? "清除搜索：当前无关键字"
                  : "清除搜索：${FollowUserService.instance.searchKeyword.value}",
              onTap: FollowUserService.instance.clearSearchKeyword,
            ),
            AppStyle.vGap32,
            Text(
              "进入关注页时刷新",
              style: AppStyle.titleStyleWhite.copyWith(fontSize: 26.w),
            ),
            AppStyle.vGap16,
            Text(
              "这是进页刷新，不是定时刷新。开启后，每次进入关注页会先显示本地列表，再异步刷新一次关注状态；关注过多时可能触发抖音限制。",
              style: AppStyle.subTextStyleWhite,
            ),
            AppStyle.vGap16,
            _buildToggleButton(
              label: AppSettingsController.instance.followRefreshOnEnter.value
                  ? "进入关注页时刷新：开"
                  : "进入关注页时刷新：关",
              onTap: () async {
                final current =
                    AppSettingsController.instance.followRefreshOnEnter.value;
                if (!current) {
                  final confirmed = await Utils.showAlertDialog(
                    "这是进页刷新，不是十分钟定时刷新。开启后，每次进入关注页都会先显示本地列表，再异步刷新一次关注状态；关注过多时可能触发抖音限制。",
                    title: "风险提示",
                    confirm: "继续开启",
                  );
                  if (!confirmed) {
                    return;
                  }
                }
                FollowUserService.instance.setRefreshOnEnter(!current);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStyleButton(String value, String label) {
    final selected =
        AppSettingsController.instance.followDisplayStyle.value == value;
    return HighlightButton(
      focusNode: AppFocusNode(),
      text: label,
      selected: selected,
      onTap: () {
        FollowUserService.instance.setDisplayStyle(value);
      },
    );
  }

  Widget _buildToggleButton({
    required String label,
    required VoidCallback onTap,
  }) {
    return HighlightButton(
      focusNode: AppFocusNode(),
      text: label,
      onTap: onTap,
    );
  }

  Widget _buildBatchActionBar() {
    final service = FollowUserService.instance;
    return Center(
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.w),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(190),
          borderRadius: AppStyle.radius16,
          border: Border.all(color: Colors.white24),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Obx(
            () => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "已选 ${service.selectedFollowIds.length}",
                  style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
                ),
                AppStyle.hGap16,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.select_all,
                  text: "全选",
                  onTap: service.selectAllDisplayed,
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.swap_horiz,
                  text: "反选",
                  onTap: service.invertSelectionDisplayed,
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.label_outline,
                  text: "标签",
                  onTap: service.selectedFollowIds.isEmpty
                      ? null
                      : _showBatchTagDialog,
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.star,
                  text: "特别关注",
                  onTap: service.selectedFollowIds.isEmpty
                      ? null
                      : () => service.setSpecialFollowForIds(
                            service.selectedFollowIds,
                            true,
                          ),
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.star_border,
                  text: "取消特别",
                  onTap: service.selectedFollowIds.isEmpty
                      ? null
                      : () => service.setSpecialFollowForIds(
                            service.selectedFollowIds,
                            false,
                          ),
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.delete_outline,
                  text: "取消关注",
                  onTap: service.selectedFollowIds.isEmpty
                      ? null
                      : _confirmBatchDelete,
                ),
                AppStyle.hGap12,
                HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.close,
                  text: "退出",
                  onTap: service.exitBatchMode,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmBatchDelete() async {
    final service = FollowUserService.instance;
    final count = service.selectedFollowIds.length;
    final confirmed = await Utils.showAlertDialog(
      "确定取消关注选中的 $count 个主播吗？此操作会同时移除其标签关系。",
      title: "批量取消关注",
      confirm: "取消关注",
    );
    if (!confirmed) {
      return;
    }
    final ids = service.selectedFollowIds.toList();
    await service.deleteFollowsByIds(ids);
    service.exitBatchMode();
    SmartDialog.showToast("已取消关注 $count 个主播");
  }

  void _showBatchTagDialog() {
    final service = FollowUserService.instance;
    final selectedIds = service.selectedFollowIds.toSet();
    if (selectedIds.isEmpty) {
      return;
    }
    Utils.showSystemRightDialog(
      width: 760.w,
      child: Obx(
        () => ListView(
          padding: AppStyle.edgeInsetsA24,
          children: [
            Text(
              "批量设置标签（${selectedIds.length}）",
              style: AppStyle.titleStyleWhite,
            ),
            AppStyle.vGap12,
            Text(
              "勾选表示全部属于该标签，半选表示部分属于；点按标签可增量加入或整体移除。",
              style: AppStyle.subTextStyleWhite,
            ),
            AppStyle.vGap24,
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.add,
              text: "新建标签并加入所选",
              onTap: () => _showAddTagDialog(assignFollowIds: selectedIds),
            ),
            AppStyle.vGap12,
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.label_off_outlined,
              text: "清空全部标签",
              onTap: () => service.setFollowTagIds(selectedIds, <String>{}),
            ),
            AppStyle.vGap16,
            ...service.followTagList.map((tag) {
              final count = tag.userId.where(selectedIds.contains).length;
              final all = count == selectedIds.length;
              final partial = count > 0 && !all;
              final icon = all
                  ? Icons.check_box
                  : partial
                      ? Icons.indeterminate_check_box
                      : Icons.check_box_outline_blank;
              return Padding(
                padding: EdgeInsets.only(bottom: 12.w),
                child: HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: icon,
                  text: "${tag.tag}（$count/${selectedIds.length}）",
                  selected: all,
                  onTap: () async {
                    if (all) {
                      await service.removeFollowsFromTag(
                        selectedIds,
                        tag.id,
                      );
                    } else {
                      await service.addFollowsToTag(selectedIds, tag.id);
                    }
                  },
                ),
              );
            }),
            AppStyle.vGap16,
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.check,
              text: "完成",
              onTap: Get.back,
            ),
          ],
        ),
      ),
    );
  }

  void _showSortDialog() {
    final service = FollowUserService.instance;
    Utils.showSystemRightDialog(
      width: 720.w,
      child: Obx(
        () => ListView(
          padding: AppStyle.edgeInsetsA24,
          children: [
            Text("关注排序", style: AppStyle.titleStyleWhite),
            AppStyle.vGap16,
            Text(
              service.sortDescending.value ? "当前方向：降序" : "当前方向：升序",
              style: AppStyle.subTextStyleWhite,
            ),
            AppStyle.vGap16,
            ...FollowSortType.values.map(
              (type) => Padding(
                padding: EdgeInsets.only(bottom: 12.w),
                child: HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: service.sortType.value == type
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  text: type.label,
                  selected: service.sortType.value == type,
                  onTap: () => service.setSortType(type),
                ),
              ),
            ),
            AppStyle.vGap16,
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.swap_vert,
              text: "切换升降序",
              onTap: service.toggleSortDirection,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingPaginationBar() {
    return Center(
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.w),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(160),
          borderRadius: AppStyle.radius16,
          border: Border.all(color: Colors.white24),
        ),
        child: Obx(
          () => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HighlightButton(
                focusNode: AppFocusNode(),
                iconData: Icons.chevron_left,
                text: "上一页",
                onTap: FollowUserService.instance.currentDisplayPage.value > 1
                    ? FollowUserService.instance.goToPreviousPage
                    : null,
              ),
              AppStyle.hGap16,
              Text(
                "${FollowUserService.instance.currentDisplayPage.value}/${FollowUserService.instance.totalDisplayPages.value}",
                style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
              ),
              AppStyle.hGap16,
              HighlightButton(
                focusNode: AppFocusNode(),
                iconData: Icons.chevron_right,
                text: "下一页",
                onTap: FollowUserService.instance.currentDisplayPage.value <
                        FollowUserService.instance.totalDisplayPages.value
                    ? FollowUserService.instance.goToNextPage
                    : null,
              ),
              AppStyle.hGap16,
              HighlightButton(
                focusNode: AppFocusNode(),
                iconData: Icons.refresh,
                text: "刷新当前页",
                onTap: FollowUserService.instance.refreshCurrentPageStatus,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRefreshProgress() {
    final progress = FollowUserService.instance.refreshProgress.value;
    if (!progress.active) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: 12.w, left: 48.w, right: 48.w),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 14.w),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(progress.automatic ? 120 : 160),
          borderRadius: AppStyle.radius16,
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    progress.stage,
                    style: AppStyle.textStyleWhite.copyWith(fontSize: 24.w),
                  ),
                ),
                Text(
                  "${progress.resolvedCount}/${progress.total}",
                  style: AppStyle.textStyleWhite.copyWith(fontSize: 24.w),
                ),
              ],
            ),
            if (progress.detail.isNotEmpty) ...[
              AppStyle.vGap8,
              Text(
                progress.detail,
                style: AppStyle.textStyleWhite.copyWith(fontSize: 20.w),
              ),
            ],
            AppStyle.vGap12,
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress.total > 0 ? progress.percent : null,
                minHeight: 8.w,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Colors.lightGreenAccent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvFollowLayoutSpec {
  final AnchorCardDisplayStyle displayStyle;
  final int crossAxisCount;
  final double mainAxisExtent;
  final double mainAxisSpacing;
  final double crossAxisSpacing;

  const _TvFollowLayoutSpec({
    required this.displayStyle,
    required this.crossAxisCount,
    required this.mainAxisExtent,
    required this.mainAxisSpacing,
    required this.crossAxisSpacing,
  });
}
