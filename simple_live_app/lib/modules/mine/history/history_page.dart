import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/mine/history/history_controller.dart';
import 'package:simple_live_app/modules/mine/history/history_sort.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/page_grid_view.dart';

class HistoryPage extends GetView<HistoryController> {
  const HistoryPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    var rowCount = isDesktop ? 1 : MediaQuery.of(context).size.width ~/ 500;
    if (rowCount < 1) {
      rowCount = 1;
    }
    return Obx(() {
      final selectionMode = controller.selectionMode.value;
      return Scaffold(
        appBar: selectionMode
            ? _buildSelectionAppBar(context)
            : _buildDefaultAppBar(context),
        bottomNavigationBar: selectionMode ? _buildSelectionBar(context) : null,
        body: Stack(
          children: [
            PageGridView(
              padding: AppStyle.pagePadding(),
              crossAxisSpacing: 12,
              crossAxisCount: rowCount,
              pageController: controller,
              firstRefresh: true,
              itemBuilder: (_, i) {
                var item = controller.list[i];
                var site = Sites.allSites[item.siteId]!;
                return Dismissible(
                  key: ValueKey(item.id),
                  direction: selectionMode
                      ? DismissDirection.none
                      : DismissDirection.endToStart,
                  background: Container(
                    color: Colors.red,
                    padding: AppStyle.edgeInsetsA12,
                    alignment: Alignment.centerRight,
                    child: const Icon(
                      Icons.delete,
                      color: Colors.white,
                    ),
                  ),
                  confirmDismiss: (direction) async {
                    if (selectionMode) {
                      return false;
                    }
                    return await Utils.showAlertDialog(
                      "确定要删除此记录吗?",
                      title: "删除记录",
                    );
                  },
                  onDismissed: (_) {
                    controller.removeItem(item);
                  },
                  child: Obx(() {
                    final selected = controller.selectedIds.contains(item.id);
                    return ListTile(
                      selected: selected,
                      leading: selectionMode
                          ? Checkbox(
                              value: selected,
                              onChanged: (_) =>
                                  controller.toggleSelection(item),
                            )
                          : NetImage(
                              item.face,
                              width: 48,
                              height: 48,
                              borderRadius: 24,
                            ),
                      title: Text(item.userName),
                      subtitle: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Image.asset(
                                  site.logo,
                                  width: 20,
                                ),
                                AppStyle.hGap4,
                                Text(
                                  site.name,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            Utils.parseTime(item.updateTime),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                      onTap: () {
                        if (selectionMode) {
                          controller.toggleSelection(item);
                          return;
                        }
                        final onRoomSelected = controller.onRoomSelected;
                        if (onRoomSelected != null) {
                          Get.back();
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            onRoomSelected(site, item.roomId);
                          });
                          return;
                        }
                        AppNavigator.toLiveRoomDetail(
                          site: site,
                          roomId: item.roomId,
                        );
                      },
                      onLongPress: () {
                        if (!selectionMode) {
                          controller.enterSelection(item.id);
                        }
                      },
                    );
                  }),
                );
              },
            ),
            Obx(() {
              final visible = controller.searchActive.value &&
                  controller.searchKeyword.value.trim().isNotEmpty &&
                  controller.list.isEmpty &&
                  !controller.pageLoadding.value;
              if (!visible) {
                return const SizedBox.shrink();
              }
              return const Center(
                child: Text(
                  "没有匹配的观看记录",
                  style: TextStyle(color: Colors.grey),
                ),
              );
            }),
          ],
        ),
      );
    });
  }

  PreferredSizeWidget _buildDefaultAppBar(BuildContext context) {
    return AppBar(
      title: Obx(() {
        if (!controller.searchActive.value) {
          return const Text("观看记录");
        }
        return TextField(
          controller: controller.searchEditController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: controller.setSearchKeyword,
          decoration: InputDecoration(
            hintText: "搜索主播名、房间号或平台",
            isDense: true,
            border: InputBorder.none,
            suffixIcon: controller.searchKeyword.value.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: controller.clearSearchKeyword,
                  ),
          ),
        );
      }),
      actions: [
        Obx(
          () => controller.searchActive.value
              ? IconButton(
                  tooltip: "退出搜索",
                  onPressed: () => controller.setSearchActive(false),
                  icon: const Icon(Icons.close),
                )
              : IconButton(
                  tooltip: "搜索",
                  onPressed: () => controller.setSearchActive(true),
                  icon: const Icon(Icons.search),
                ),
        ),
        _buildSortMenu(context),
        IconButton(
          tooltip: "批量管理",
          onPressed: () => controller.enterSelection(),
          icon: const Icon(Icons.checklist),
        ),
        TextButton.icon(
          onPressed: controller.clean,
          icon: const Icon(Icons.delete_outline),
          label: const Text("清空"),
        ),
      ],
    );
  }

  PreferredSizeWidget _buildSelectionAppBar(BuildContext context) {
    final allSelected =
        controller.selectedIds.length == controller.list.length &&
            controller.list.isNotEmpty;
    return AppBar(
      leading: IconButton(
        tooltip: "退出多选",
        onPressed: controller.exitSelection,
        icon: const Icon(Icons.close),
      ),
      title: Obx(() => Text("已选 ${controller.selectedIds.length} 项")),
      actions: [
        TextButton(
          onPressed: allSelected
              ? controller.exitSelection
              : controller.selectAllVisible,
          child: Text(allSelected ? "取消全选" : "全选"),
        ),
        TextButton(
          onPressed: controller.invertVisibleSelection,
          child: const Text("反选"),
        ),
        IconButton(
          tooltip: "删除选中",
          onPressed: controller.deleteSelected,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  Widget _buildSelectionBar(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Obx(
                () => Text(
                  "当前列表共 ${controller.list.length} 条，已选 ${controller.selectedIds.length} 条",
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: controller.deleteSelected,
              icon: const Icon(Icons.delete_outline),
              label: const Text("删除"),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSortMenu(BuildContext context) {
    return Obx(() {
      final type = controller.sortType.value;
      final descending = controller.sortDescending.value;
      return PopupMenuButton<String>(
        tooltip: "排序方式",
        icon: const Icon(Icons.sort),
        onSelected: (value) {
          if (value == "direction") {
            controller.toggleSortDirection();
            return;
          }
          final selected = HistorySortType.values.firstWhere(
            (item) => item.name == value,
            orElse: () => HistorySortType.updateTime,
          );
          controller.setSortType(selected);
        },
        itemBuilder: (context) {
          return [
            for (final item in HistorySortType.values)
              PopupMenuItem<String>(
                value: item.name,
                child: Row(
                  children: [
                    Icon(
                      type == item ? Icons.check : Icons.sort,
                      size: 18,
                    ),
                    AppStyle.hGap12,
                    Text(item.label),
                  ],
                ),
              ),
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: "direction",
              child: Row(
                children: [
                  Icon(
                    descending ? Icons.arrow_downward : Icons.arrow_upward,
                    size: 18,
                  ),
                  AppStyle.hGap12,
                  Text(descending ? "降序" : "升序"),
                ],
              ),
            ),
          ];
        },
      );
    });
  }
}
