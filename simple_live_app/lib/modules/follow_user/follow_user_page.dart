import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/platform_utils.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_sort.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_controller.dart';
import 'package:simple_live_app/services/current_room_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/filter_button.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/live_room_grid_layout.dart';
import 'package:simple_live_app/widgets/page_grid_view.dart';

class FollowUserPage extends GetView<FollowUserController> {
  const FollowUserPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("关注用户"),
        actions: [
          IconButton(
            tooltip: "搜索主播",
            onPressed: () => _showSearchDialog(context),
            icon: Obx(
              () => Icon(
                controller.searchKeyword.value.isEmpty
                    ? Icons.search
                    : Icons.manage_search,
              ),
            ),
          ),
          IconButton(
            tooltip: "显示与筛选",
            onPressed: () => _showDisplaySheet(context),
            icon: const Icon(Icons.tune),
          ),
          IconButton(
            tooltip: "排序方式",
            onPressed: () => _showSortSheet(context),
            icon: const Icon(Icons.sort),
          ),
          Obx(
            () => controller.batchMode.value
                ? TextButton(
                    onPressed: controller.exitBatchMode,
                    child: Text("退出(${controller.selectedFollowIds.length})"),
                  )
                : TextButton.icon(
                    onPressed: () => controller.enterBatchMode(),
                    icon: const Icon(Icons.checklist),
                    label: const Text("批量"),
                  ),
          ),
          Obx(
            () => Visibility(
              visible: controller.paginationEnabled.value,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: "上一页",
                    onPressed: controller.currentDisplayPage.value > 1
                        ? controller.goToPreviousPage
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    "${controller.currentDisplayPage.value}/${controller.totalDisplayPages.value}",
                  ),
                  IconButton(
                    tooltip: "下一页",
                    onPressed: controller.currentDisplayPage.value <
                            controller.totalDisplayPages.value
                        ? controller.goToNextPage
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                  IconButton(
                    tooltip: "刷新当前页",
                    onPressed: controller.refreshCurrentPageStatus,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: controller.selectedTagId.value ==
                            FollowUserController.allTagId
                        ? "刷新全部关注"
                        : "刷新标签：${controller.selectedTagName}",
                    onPressed: controller.refreshAllStatus,
                    icon: const Icon(Icons.sync),
                  ),
                ],
              ),
            ),
          ),
          if (PlatformUtils.supportsInlineMultiRoom) ...[
            Obx(
              () => TextButton.icon(
                onPressed: controller.multiSelectMode.value
                    ? controller.openSelectedMultiRooms
                    : controller.toggleMultiSelectMode,
                icon: Icon(
                  controller.multiSelectMode.value
                      ? Icons.grid_view
                      : Icons.grid_view_outlined,
                ),
                label: Text(
                  controller.multiSelectMode.value
                      ? "开始同屏(${controller.selectedMultiRoomKeys.length})"
                      : "多开同屏",
                ),
              ),
            ),
            Obx(
              () => Visibility(
                visible: controller.multiSelectMode.value,
                child: IconButton(
                  tooltip: "取消多选",
                  onPressed: controller.toggleMultiSelectMode,
                  icon: const Icon(Icons.close),
                ),
              ),
            ),
          ],
          PopupMenuButton(
            itemBuilder: (context) {
              return const [
                PopupMenuItem(
                  value: 0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Remix.save_2_line),
                      AppStyle.hGap12,
                      Text("导出文件")
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 1,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Remix.folder_open_line),
                      AppStyle.hGap12,
                      Text("导入文件")
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 2,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Remix.text),
                      AppStyle.hGap12,
                      Text("导出文本"),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 3,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Remix.file_text_line),
                      AppStyle.hGap12,
                      Text("导入文本"),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Remix.price_tag_line),
                      AppStyle.hGap12,
                      Text("标签管理"),
                    ],
                  ),
                ),
              ];
            },
            onSelected: (value) {
              if (value == 0) {
                FollowService.instance.exportFile();
              } else if (value == 1) {
                FollowService.instance.inputFile();
              } else if (value == 2) {
                FollowService.instance.exportText();
              } else if (value == 3) {
                FollowService.instance.inputText();
              } else if (value == 4) {
                showTagsManager();
              }
            },
          ),
        ],
        leading: Obx(
          () => FollowService.instance.updating.value
              ? const IconButton(
                  onPressed: null,
                  icon: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : IconButton(
                  tooltip: controller.selectedTagId.value ==
                          FollowUserController.allTagId
                      ? "刷新全部关注"
                      : "刷新标签：${controller.selectedTagName}",
                  onPressed: controller.refreshAllStatus,
                  icon: const Icon(Icons.refresh),
                ),
        ),
      ),
      bottomNavigationBar: Obx(
        () => controller.batchMode.value
            ? _buildBatchActionBar(context)
            : const SizedBox.shrink(),
      ),
      body: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Obx(
                () => Visibility(
                  visible: controller.paginationEnabled.value,
                  child: Padding(
                    padding: AppStyle.edgeInsetsH8.copyWith(top: 8),
                    child: Text(
                      "当前页刷新只处理当前显示结果；刷新“${controller.refreshTagLabel}”会忽略搜索、平台和开播状态，只刷新该标签内的关注。",
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ),
              Obx(
                () => _buildRefreshProgress(context),
              ),
              Obx(
                () => _buildActiveFilterBar(context),
              ),
              Expanded(
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    controller.updateBackToTopVisibility();
                    return false;
                  },
                  child: LayoutBuilder(
                    builder: (context, constraints) => Obx(
                      () {
                        final layout = _resolveLayoutSpec(constraints.maxWidth);
                        return GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragEnd: (details) {
                            if (!controller.paginationEnabled.value) {
                              return;
                            }
                            final velocity = details.primaryVelocity ?? 0;
                            if (velocity < -260) {
                              controller.goToNextPage();
                            } else if (velocity > 260) {
                              controller.goToPreviousPage();
                            }
                          },
                          child: PageGridView(
                            header: _buildTagPanelHeader(context),
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
                            crossAxisSpacing: layout.crossAxisSpacing,
                            mainAxisSpacing: layout.mainAxisSpacing,
                            mainAxisExtent: layout.mainAxisExtent,
                            childAspectRatio: layout.childAspectRatio,
                            useFixedGrid: layout.useFixedGrid,
                            crossAxisCount: layout.crossAxisCount,
                            pageController: controller,
                            firstRefresh: false,
                            showPCRefreshButton: false,
                            itemBuilder: (_, i) {
                              final item = controller.list[i];
                              final isCurrent =
                                  "${item.siteId}_${item.roomId}" ==
                                      CurrentRoomService.instance.currentKey;
                              return Obx(() {
                                final currentBatchMode =
                                    controller.batchMode.value;
                                final selected = currentBatchMode
                                    ? controller.selectedFollowIds
                                        .contains(item.id)
                                    : controller.isSelectedForMultiRoom(item);
                                return FollowUserItem(
                                  item: item,
                                  style: layout.itemStyle,
                                  showLiveCover: AppSettingsController
                                      .instance.followShowLiveCover.value,
                                  multiSelectMode: currentBatchMode ||
                                      controller.multiSelectMode.value,
                                  selectedForMultiRoom: selected,
                                  onSpecialTap: currentBatchMode
                                      ? null
                                      : () {
                                          controller.toggleSpecialFollow(item);
                                        },
                                  onRemove: currentBatchMode
                                      ? null
                                      : () {
                                          controller.removeItem(item);
                                        },
                                  onTap: () {
                                    if (currentBatchMode) {
                                      controller.toggleBatchSelection(item);
                                      return;
                                    }
                                    if (PlatformUtils.supportsInlineMultiRoom &&
                                        controller.multiSelectMode.value) {
                                      controller.toggleMultiRoomItem(item);
                                      return;
                                    }
                                    controller.openFollowRoom(item);
                                  },
                                  onLongPress: () {
                                    if (currentBatchMode) {
                                      controller.toggleBatchSelection(item);
                                      return;
                                    }
                                    setFollowTagDialog(item);
                                  },
                                  playing: isCurrent,
                                );
                              });
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
          Obx(
            () => controller.paginationEnabled.value
                ? Positioned(
                    left: 16,
                    right: 16,
                    bottom: Platform.isAndroid || Platform.isIOS ? 12 : 18,
                    child: _buildFloatingPaginationBar(context),
                  )
                : const SizedBox.shrink(),
          ),
          Obx(
            () => controller.showBackToTop.value
                ? Positioned(
                    right: 16,
                    bottom: controller.paginationEnabled.value
                        ? (Platform.isAndroid || Platform.isIOS ? 84 : 90)
                        : 16,
                    child: SafeArea(
                      top: false,
                      left: false,
                      child: FloatingActionButton.small(
                        heroTag: null,
                        tooltip: "回到顶部",
                        onPressed: controller.scrollBackToTop,
                        child: const Icon(Icons.arrow_upward),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  _FollowLayoutSpec _resolveLayoutSpec(double width) {
    final style = AppSettingsController.instance.followDisplayStyle.value;
    final showLiveCover =
        AppSettingsController.instance.followShowLiveCover.value;
    final mobile = PlatformUtils.isMobileApp;
    if (style == "compact") {
      return _FollowLayoutSpec(
        itemStyle: FollowUserItemStyle.compactList,
        crossAxisCount: mobile ? 1 : (width >= 1440 ? 2 : 1),
        mainAxisExtent:
            showLiveCover ? (mobile ? 112 : 118) : (mobile ? 70 : 78),
        childAspectRatio: 3.8,
        crossAxisSpacing: 12,
        mainAxisSpacing: showLiveCover ? 10 : 8,
      );
    }
    if (style == "card") {
      final grid = LiveRoomGridLayout.resolve(
        width,
        horizontalPadding: 8,
        spacing: 12,
        detailsExtent: FollowUserItem.previewDetailsExtent,
      );
      // 无封面时卡片内容（头像/名称/徽标/操作行）高度随系统字体缩放和徽标数量
      // 变化，固定高度会截断底部按钮，改为自适应高度的瀑布流网格。
      final cardExtent =
          showLiveCover ? grid.mainAxisExtent : (mobile ? 210.0 : 222.0);
      return _FollowLayoutSpec(
        itemStyle: FollowUserItemStyle.card,
        useFixedGrid: showLiveCover,
        crossAxisCount: grid.crossAxisCount,
        mainAxisExtent: cardExtent,
        childAspectRatio: 0.9,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      );
    }
    return _FollowLayoutSpec(
      itemStyle: FollowUserItemStyle.defaultList,
      crossAxisCount: mobile ? 1 : (width >= 1520 ? 2 : 1),
      mainAxisExtent: showLiveCover ? (mobile ? 132 : 138) : (mobile ? 82 : 92),
      childAspectRatio: 3.2,
      crossAxisSpacing: 12,
      mainAxisSpacing: showLiveCover ? 10 : 8,
    );
  }

  Widget _buildActiveFilterBar(BuildContext context) {
    final settings = AppSettingsController.instance;
    final chips = <Widget>[];
    if (controller.selectedTagId.value != FollowUserController.allTagId) {
      chips.add(
        InputChip(
          label: Text("标签：${controller.selectedTagName}"),
          onDeleted: () =>
              controller.setSelectedTag(controller.filterTagOptions.first),
        ),
      );
    }
    if (controller.searchKeyword.value.isNotEmpty) {
      chips.add(
        InputChip(
          label: Text("搜索：${controller.searchKeyword.value}"),
          onDeleted: controller.clearSearchKeyword,
        ),
      );
    }
    // 这两个开关开启时常驻可关，避免折叠面板里的提示文本只能看不能操作。
    if (settings.followOnlyLive.value) {
      chips.add(
        InputChip(
          label: const Text("仅显示开播"),
          onDeleted: () => controller.setOnlyLive(false),
        ),
      );
    }
    if (settings.followRefreshOnEnter.value) {
      chips.add(
        InputChip(
          label: const Text("进页自动刷新"),
          onDeleted: () => controller.setRefreshOnEnter(false),
        ),
      );
    }
    if (chips.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: AppStyle.edgeInsetsH8.copyWith(bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: chips,
      ),
    );
  }

  /// Sliver 头部：跟随列表自然滚动，高度由内容自适应，无硬编码估算。
  Widget _buildTagPanelHeader(BuildContext context) {
    return Container(
      margin: AppStyle.edgeInsetsH8.copyWith(top: 8, bottom: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.grey.withAlpha(50)
            : Colors.white70,
        borderRadius: AppStyle.radius12,
        border: Border.all(color: Colors.grey.withAlpha(25)),
      ),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppStyle.radius12),
        clipBehavior: Clip.antiAlias,
        child: Obx(() {
          final expanded = controller.tagPanelExpanded.value;
          final colorScheme = Theme.of(context).colorScheme;
          final activeToggles = <String>[
            if (AppSettingsController.instance.followOnlyLive.value) "仅开播",
            if (AppSettingsController.instance.followRefreshOnEnter.value)
              "自动刷新",
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: controller.toggleTagPanel,
                child: Padding(
                  padding: AppStyle.edgeInsetsH12.copyWith(top: 8, bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(
                              Icons.sell_outlined,
                              size: 18,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            AppStyle.hGap8,
                            Text(
                              "标签",
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            if (!expanded) ...[
                              AppStyle.hGap8,
                              Flexible(
                                flex: 1,
                                child: Container(
                                  padding: AppStyle.edgeInsetsH8.copyWith(
                                    top: 2,
                                    bottom: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surface,
                                    borderRadius: AppStyle.radius24,
                                    border: Border.all(
                                      color: colorScheme.outlineVariant,
                                    ),
                                  ),
                                  child: Text(
                                    controller.selectedTagName,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (activeToggles.isNotEmpty) ...[
                        AppStyle.hGap8,
                        Flexible(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Icon(
                                Icons.tune,
                                size: 14,
                                color: colorScheme.primary,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  activeToggles.join(" · "),
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      AppStyle.hGap8,
                      Text(
                        expanded ? "收起" : "展开",
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: colorScheme.primary),
                      ),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 20,
                        color: colorScheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: expanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Wrap(
                                spacing: 12,
                                children:
                                    controller.filterTagOptions.map((tag) {
                                  return FilterButton(
                                    text: tag.tag,
                                    selected: controller.selectedTagId.value ==
                                        tag.id,
                                    onTap: () => controller.setSelectedTag(tag),
                                  );
                                }).toList(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                ChoiceChip(
                                  label: const Text("按状态"),
                                  selected: controller.groupMode.value ==
                                      FollowGroupMode.liveStatus,
                                  onSelected: (_) {
                                    controller.setGroupMode(
                                      FollowGroupMode.liveStatus,
                                    );
                                  },
                                ),
                                AppStyle.hGap8,
                                ChoiceChip(
                                  label: const Text("按平台"),
                                  selected: controller.groupMode.value ==
                                      FollowGroupMode.platform,
                                  onSelected: (_) {
                                    controller.setGroupMode(
                                      FollowGroupMode.platform,
                                    );
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Wrap(
                                spacing: 12,
                                children: controller.groupOptions.map((option) {
                                  return FilterButton(
                                    text: option.title,
                                    selected:
                                        controller.selectedGroupId.value ==
                                            option.id,
                                    onTap: () {
                                      controller.setGroupOption(option);
                                    },
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _buildBatchActionBar(BuildContext context) {
    final selectedCount = controller.selectedFollowIds.length;
    return BottomAppBar(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Text("已选 $selectedCount 项"),
            AppStyle.hGap12,
            TextButton(
              onPressed: controller.selectAllFiltered,
              child: Text("全选(${controller.filteredCount})"),
            ),
            TextButton(
              onPressed: controller.invertFilteredSelection,
              child: const Text("反选"),
            ),
            FilledButton.icon(
              onPressed: selectedCount == 0
                  ? null
                  : () => _showBatchTagDialog(context),
              icon: const Icon(Icons.label_outline),
              label: const Text("标签"),
            ),
            AppStyle.hGap8,
            FilledButton.tonalIcon(
              onPressed: selectedCount == 0
                  ? null
                  : () => controller.batchSetSpecial(true),
              icon: const Icon(Icons.star),
              label: const Text("特别关注"),
            ),
            AppStyle.hGap8,
            TextButton.icon(
              onPressed: selectedCount == 0 ? null : controller.batchUnfollow,
              icon: const Icon(Icons.delete_outline),
              label: const Text("取消关注"),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSortSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Obx(
            () => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: AppStyle.edgeInsetsA12,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      "排序方式",
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                  ),
                ),
                for (final type in FollowSortType.values)
                  ListTile(
                    leading: Icon(
                      controller.sortType.value == type
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(type.label),
                    onTap: () {
                      controller.setFollowSortType(type);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    controller.sortDescending.value
                        ? Icons.arrow_downward
                        : Icons.arrow_upward,
                  ),
                  title: Text(controller.sortDescending.value ? "降序" : "升序"),
                  onTap: controller.toggleFollowSortDirection,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showBatchTagDialog(BuildContext context) {
    final selectedIds = controller.selectedFollowIds.toSet();
    if (selectedIds.isEmpty) {
      return;
    }

    final tags = controller.userTagList.toList();

    bool? initialState(FollowUserTag tag) {
      final count = tag.userId.where(selectedIds.contains).length;
      if (count == 0) {
        return false;
      }
      if (count == selectedIds.length) {
        return true;
      }
      return null;
    }

    final initial = {for (final tag in tags) tag.id: initialState(tag)};
    final current = {...initial};

    Future<void> createTag(StateSetter setState) async {
      final name = await Utils.showEditTextDialog(
        "",
        title: "新建标签",
        hintText: "最多8个字符",
        confirm: "创建并选中",
        validate: (value) =>
            value.trim().isNotEmpty && value.trim().length <= 8,
      );
      if (name == null) {
        return;
      }
      final tag = await controller.createTag(name);
      if (tag == null) {
        return;
      }
      setState(() {
        if (!tags.any((item) => item.id == tag.id)) {
          tags.add(tag);
        }
        current[tag.id] = true;
      });
    }

    Get.dialog(
      StatefulBuilder(
        builder: (dialogContext, setState) {
          return AlertDialog(
            title: Text("设置 ${selectedIds.length} 个关注的标签"),
            content: SizedBox(
              width: 380,
              height: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: AppStyle.edgeInsetsB8,
                    child: Text(
                      "半选表示所选主播中只有部分属于该标签；勾选会批量加入，取消会批量移除。",
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => createTag(setState),
                      icon: const Icon(Icons.add),
                      label: const Text("新建标签"),
                    ),
                  ),
                  Expanded(
                    child: tags.isEmpty
                        ? const Center(
                            child: Text("还没有标签，可先新建一个"),
                          )
                        : ListView(
                            children: [
                              for (final tag in tags)
                                CheckboxListTile(
                                  tristate: true,
                                  value: current[tag.id],
                                  title: Text(tag.tag),
                                  subtitle: Text("${tag.userId.length} 个成员"),
                                  onChanged: (value) {
                                    setState(() => current[tag.id] = value);
                                  },
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  final removeIds = tags.map((tag) => tag.id).toSet();
                  Get.back();
                  await controller.batchUpdateTags(
                    addTagIds: const {},
                    removeTagIds: removeIds,
                  );
                },
                child: const Text("清空全部标签"),
              ),
              TextButton(
                onPressed: () => Get.back(),
                child: const Text("取消"),
              ),
              FilledButton(
                onPressed: () async {
                  final addIds = <String>{};
                  final removeIds = <String>{};
                  for (final tag in tags) {
                    final before = initial[tag.id] ?? false;
                    final after = current[tag.id];
                    if (after == true && before != true) {
                      addIds.add(tag.id);
                    } else if (after == false && before != false) {
                      removeIds.add(tag.id);
                    }
                  }
                  Get.back();
                  await controller.batchUpdateTags(
                    addTagIds: addIds,
                    removeTagIds: removeIds,
                  );
                },
                child: const Text("应用"),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showSearchDialog(BuildContext context) async {
    final textController = TextEditingController(
      text: controller.searchKeyword.value,
    );
    await Get.dialog(
      AlertDialog(
        title: const Text("搜索主播"),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: InputDecoration(
            hintText: "只按主播名字本地搜索",
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              onPressed: () {
                textController.clear();
              },
              icon: const Icon(Icons.clear),
            ),
          ),
          onSubmitted: (value) {
            controller.setSearchKeyword(value);
            Get.back();
          },
        ),
        actions: [
          if (controller.searchKeyword.value.isNotEmpty)
            TextButton(
              onPressed: () {
                controller.clearSearchKeyword();
                Get.back();
              },
              child: const Text("清空"),
            ),
          TextButton(
            onPressed: () {
              Get.back();
            },
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () {
              controller.setSearchKeyword(textController.text);
              Get.back();
            },
            child: const Text("搜索"),
          ),
        ],
      ),
    );
  }

  void _showDisplaySheet(BuildContext context) {
    Utils.showBottomSheet(
      title: "显示与筛选",
      child: Obx(
        () {
          final settings = AppSettingsController.instance;
          return SingleChildScrollView(
            child: Padding(
              padding: AppStyle.edgeInsetsH8.copyWith(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text("显示样式"),
                    subtitle: Text("默认关闭封面时使用头像信息布局，开启后显示直播间封面图"),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildStyleChip(
                          "default", "默认", settings.followDisplayStyle.value),
                      _buildStyleChip(
                          "compact", "紧凑", settings.followDisplayStyle.value),
                      _buildStyleChip(
                          "card", "卡片", settings.followDisplayStyle.value),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text("展示直播封面"),
                    subtitle: const Text("开启后显示直播间封面图；关闭时只显示主播头像和信息"),
                    value: settings.followShowLiveCover.value,
                    onChanged: controller.setShowLiveCover,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text("仅显示开播"),
                    subtitle: const Text("在当前平台/状态分组结果上再只保留已开播主播"),
                    value: settings.followOnlyLive.value,
                    onChanged: controller.setOnlyLive,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text("进入关注页后自动刷新"),
                    subtitle: const Text("先显示本地列表，再异步全量刷新；关注过多时极易触发抖音限制"),
                    value: settings.followRefreshOnEnter.value,
                    onChanged: (value) async {
                      if (value) {
                        final confirmed = await Utils.showAlertDialog(
                          "开启后，每次进入关注页都会先显示本地列表，再异步发起一次全量刷新。关注过多时，极其容易触发抖音限制，尤其是抖音关注较多时更明显。",
                          title: "风险提示",
                          confirm: "继续开启",
                        );
                        if (!confirmed) {
                          return;
                        }
                      }
                      controller.setRefreshOnEnter(value);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStyleChip(String value, String label, String currentValue) {
    return ChoiceChip(
      label: Text(label),
      selected: currentValue == value,
      onSelected: (_) {
        controller.setDisplayStyle(value);
      },
    );
  }

  Widget _buildFloatingPaginationBar(BuildContext context) {
    return SafeArea(
      top: false,
      child: Center(
        child: Material(
          elevation: 8,
          color: Theme.of(context).colorScheme.surface.withAlpha(242),
          borderRadius: AppStyle.radius8,
          child: Padding(
            padding: AppStyle.edgeInsetsH12.add(AppStyle.edgeInsetsV4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: "上一页",
                  onPressed: controller.currentDisplayPage.value > 1
                      ? controller.goToPreviousPage
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  "${controller.currentDisplayPage.value}/${controller.totalDisplayPages.value}",
                ),
                IconButton(
                  tooltip: "下一页",
                  onPressed: controller.currentDisplayPage.value <
                          controller.totalDisplayPages.value
                      ? controller.goToNextPage
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
                AppStyle.hGap8,
                TextButton.icon(
                  onPressed: controller.refreshCurrentPageStatus,
                  icon: const Icon(Icons.refresh),
                  label: const Text("当前页"),
                ),
                AppStyle.hGap4,
                TextButton.icon(
                  onPressed: controller.refreshAllStatus,
                  icon: const Icon(Icons.sync),
                  label: Text(controller.refreshTagLabel),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRefreshProgress(BuildContext context) {
    final progress = FollowService.instance.refreshProgress.value;
    if (!progress.active) {
      return const SizedBox.shrink();
    }
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: AppStyle.edgeInsetsH8.copyWith(top: 4, bottom: 4),
      child: Material(
        color: colorScheme.surfaceContainerHighest.withAlpha(
          progress.automatic ? 180 : 220,
        ),
        borderRadius: AppStyle.radius8,
        child: Padding(
          padding: AppStyle.edgeInsetsA12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      progress.stage,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  Text("${progress.resolvedCount}/${progress.total}"),
                ],
              ),
              if (progress.detail.isNotEmpty) ...[
                AppStyle.vGap4,
                Text(
                  progress.detail,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              AppStyle.vGap8,
              LinearProgressIndicator(
                value: progress.total > 0 ? progress.percent : null,
                minHeight: 6,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void setFollowTagDialog(FollowUser item) {
    List<FollowUserTag> copiedList = [
      controller.tagList.first,
      ...controller.tagList.skip(3),
    ];
    Rx<FollowUserTag> checkTag = copiedList
        .firstWhere(
          (tag) => tag.tag == item.tag,
          orElse: () => copiedList.first,
        )
        .obs;
    final ScrollController scrollController = ScrollController();
    Get.dialog(
      AlertDialog(
        contentPadding: const EdgeInsets.all(16.0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12.0),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  '设置标签',
                  style: TextStyle(fontSize: 18),
                ),
                IconButton(
                  icon: const Icon(Icons.check),
                  onPressed: () {
                    controller.setItemTag(item, checkTag.value);
                    Get.back();
                  },
                ),
              ],
            ),
            const Divider(),
            Obx(
              () {
                int selectedIndex = copiedList.indexOf(checkTag.value);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (selectedIndex >= 0) {
                    scrollController.animateTo(
                      selectedIndex * 60.0,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                    );
                  }
                });
                return SizedBox(
                  height: 300,
                  width: 300,
                  child: RadioGroup(
                    groupValue: checkTag.value,
                    onChanged: (value) {
                      checkTag.value = value!;
                    },
                    child: ListView.builder(
                      controller: scrollController,
                      itemCount: copiedList.length,
                      itemBuilder: (context, index) {
                        var tagItem = copiedList[index];
                        return Container(
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: Colors.grey.shade300,
                                width: 1.0,
                              ),
                            ),
                          ),
                          child: RadioListTile<FollowUserTag>(
                            title: Text(tagItem.tag),
                            value: tagItem,
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void showTagsManager() {
    Utils.showBottomSheet(
      title: '标签管理',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppStyle.divider,
          ListTile(
            title: const Text("添加标签"),
            leading: const Icon(Icons.add),
            onTap: () {
              editTagDialog("添加标签");
            },
          ),
          AppStyle.divider,
          Expanded(
            child: Obx(
              () => ReorderableListView.builder(
                itemCount: controller.userTagList.length,
                itemBuilder: (context, index) {
                  FollowUserTag item = controller.userTagList[index];
                  return ListTile(
                    key: ValueKey(item.id),
                    title: GestureDetector(
                      child: Text(item.tag),
                      onLongPress: () {
                        editTagDialog("修改标签", followUserTag: item);
                      },
                    ),
                    subtitle: Text(
                      "${item.userId.length} 个关注",
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    leading: IconButton(
                      icon: const Icon(Icons.delete),
                      tooltip: "删除标签",
                      onPressed: () {
                        controller.removeTag(item);
                      },
                    ),
                    trailing: PopupMenuButton<String>(
                      tooltip: "更多操作",
                      onSelected: (value) {
                        switch (value) {
                          case "rename":
                            editTagDialog("修改标签", followUserTag: item);
                            break;
                          case "addFollows":
                            showFollowPickerForTag(item);
                            break;
                          case "merge":
                            mergeTagDialog(item);
                            break;
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: "addFollows",
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.playlist_add),
                              AppStyle.hGap12,
                              Text("添加关注"),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: "rename",
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.edit_outlined),
                              AppStyle.hGap12,
                              Text("重命名"),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: "merge",
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.merge_type),
                              AppStyle.hGap12,
                              Text("合并到其他标签"),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
                onReorder: (int oldIndex, int newIndex) {
                  controller.updateTagOrder(oldIndex, newIndex);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 多选关注并加入指定标签。增量加入，不覆盖关注已有的其他标签。
  void showFollowPickerForTag(FollowUserTag tag) {
    final follows = FollowService.instance.followList.toList();
    if (follows.isEmpty) {
      SmartDialog.showToast("还没有关注的直播间");
      return;
    }
    final memberIds = tag.userId.toSet();
    final tagNamesByFollowId = <String, List<String>>{};
    for (final userTag in controller.userTagList) {
      for (final id in userTag.userId) {
        tagNamesByFollowId.putIfAbsent(id, () => []).add(userTag.tag);
      }
    }
    final selected = <String>{};
    var keyword = "";
    var visibleFollows = follows;
    var selectableIds = <String>{
      for (final item in follows)
        if (!memberIds.contains(item.id)) item.id,
    };

    void applyKeyword(String value) {
      keyword = value.trim().toLowerCase();
      if (keyword.isEmpty) {
        visibleFollows = follows;
      } else {
        visibleFollows = follows
            .where(
              (item) =>
                  item.userName.toLowerCase().contains(keyword) ||
                  item.roomId.toLowerCase().contains(keyword),
            )
            .toList();
      }
      selectableIds = {
        for (final item in visibleFollows)
          if (!memberIds.contains(item.id)) item.id,
      };
    }

    applyKeyword("");

    Get.dialog(
      StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            contentPadding: const EdgeInsets.all(16.0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12.0),
            ),
            title: Text('添加关注到「${tag.tag}」'),
            content: SizedBox(
              width: 380,
              height: 460,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: "搜索主播名或房间号",
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) {
                      setState(() => applyKeyword(value));
                    },
                  ),
                  AppStyle.vGap8,
                  Row(
                    children: [
                      TextButton(
                        onPressed: selectableIds.isEmpty
                            ? null
                            : () => setState(
                                  () => selected.addAll(selectableIds),
                                ),
                        child: const Text("全选结果"),
                      ),
                      TextButton(
                        onPressed: selectableIds.isEmpty
                            ? null
                            : () => setState(() {
                                  for (final id in selectableIds) {
                                    if (!selected.remove(id)) {
                                      selected.add(id);
                                    }
                                  }
                                }),
                        child: const Text("反选"),
                      ),
                      TextButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () => setState(selected.clear),
                        child: const Text("清空"),
                      ),
                    ],
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: visibleFollows.length,
                      itemBuilder: (context, index) {
                        final item = visibleFollows[index];
                        final alreadyInTag = memberIds.contains(item.id);
                        final tagNames =
                            (tagNamesByFollowId[item.id] ?? const []).join("、");
                        return CheckboxListTile(
                          dense: true,
                          value: selected.contains(item.id) || alreadyInTag,
                          onChanged: alreadyInTag
                              ? null
                              : (checked) {
                                  setState(() {
                                    checked == true
                                        ? selected.add(item.id)
                                        : selected.remove(item.id);
                                  });
                                },
                          title: Text(
                            item.userName,
                            style: TextStyle(
                              fontSize: 14,
                              color: alreadyInTag ? Colors.grey : null,
                            ),
                          ),
                          subtitle: Text(
                            alreadyInTag
                                ? "已在该标签"
                                : (tagNames.isEmpty ? "当前无标签" : tagNames),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Get.back(), child: const Text("取消")),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () async {
                        final ids = selected.toList();
                        Get.back();
                        final (added, skipped) =
                            await controller.moveFollowsToTag(ids, tag);
                        SmartDialog.showToast(
                          "已添加 $added 个，跳过 $skipped 个已在标签内的关注",
                        );
                      },
                child: Text("加入(${selected.length})"),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 把 source 标签合并到其他用户标签
  void mergeTagDialog(FollowUserTag source) {
    final candidates =
        controller.userTagList.where((t) => t.id != source.id).toList();
    if (candidates.isEmpty) {
      SmartDialog.showToast("没有其他标签可合并");
      return;
    }
    Rx<FollowUserTag> checkTag = candidates.first.obs;
    Get.dialog(
      AlertDialog(
        contentPadding: const EdgeInsets.all(16.0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12.0),
        ),
        title: Text('合并「${source.tag}」'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "选择合并目标：${source.tag} 的 ${source.userId.length} 个关注"
              "将全部移入目标标签，源标签删除。",
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 240,
              width: 300,
              child: Obx(
                () => RadioGroup<FollowUserTag>(
                  groupValue: checkTag.value,
                  onChanged: (value) => checkTag.value = value!,
                  child: ListView.builder(
                    itemCount: candidates.length,
                    itemBuilder: (context, index) {
                      final tagItem = candidates[index];
                      return RadioListTile<FollowUserTag>(
                        dense: true,
                        title: Text(
                          "${tagItem.tag}（${tagItem.userId.length}）",
                        ),
                        value: tagItem,
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text("取消")),
          TextButton(
            onPressed: () {
              Get.back();
              controller.mergeTag(source, checkTag.value);
            },
            child: const Text("合并"),
          ),
        ],
      ),
    );
  }

  void editTagDialog(String title, {FollowUserTag? followUserTag}) {
    final TextEditingController tagEditController =
        TextEditingController(text: followUserTag?.tag);
    bool upMode = title == "添加标签";
    Get.dialog(
      AlertDialog(
        contentPadding: const EdgeInsets.all(16.0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12.0),
        ),
        content: SingleChildScrollView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(Get.context!).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: const TextStyle(fontSize: 18)),
              TextField(
                controller: tagEditController,
                minLines: 1,
                maxLines: 1,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  contentPadding: AppStyle.edgeInsetsA12,
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(
                      color: Colors.grey.withAlpha(51),
                    ),
                  ),
                ),
                onSubmitted: (_) {
                  upMode
                      ? controller.addTag(tagEditController.text)
                      : controller.updateTagName(
                          followUserTag!,
                          tagEditController.text,
                        );
                  Get.back();
                },
              ),
              Container(
                margin: AppStyle.edgeInsetsB4,
                width: double.infinity,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        Get.back();
                      },
                      child: const Text('否'),
                    ),
                    TextButton(
                      onPressed: () {
                        upMode
                            ? controller.addTag(tagEditController.text)
                            : controller.updateTagName(
                                followUserTag!,
                                tagEditController.text,
                              );
                        Get.back();
                      },
                      child: const Text('是'),
                    ),
                  ],
                ),
              )
            ],
          ),
        ),
      ),
    );
  }
}

class _FollowLayoutSpec {
  final FollowUserItemStyle itemStyle;
  final int crossAxisCount;
  final double mainAxisExtent;
  final double childAspectRatio;
  final double crossAxisSpacing;
  final double mainAxisSpacing;

  /// false 时使用自适应高度的瀑布流网格，mainAxisExtent 不生效。
  final bool useFixedGrid;

  const _FollowLayoutSpec({
    required this.itemStyle,
    required this.crossAxisCount,
    required this.mainAxisExtent,
    required this.childAspectRatio,
    required this.crossAxisSpacing,
    required this.mainAxisSpacing,
    this.useFixedGrid = true,
  });
}
