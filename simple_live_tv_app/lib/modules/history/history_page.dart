import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/modules/history/history_controller.dart';
import 'package:simple_live_tv_app/modules/history/history_sort.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/card/anchor_card.dart';

class HistoryPage extends GetView<HistoryController> {
  const HistoryPage({super.key});

  Future<void> _editKeyword(BuildContext context) async {
    final textController = TextEditingController(
      text: controller.searchKeyword.value,
    );
    final keyword = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text("搜索观看记录"),
          content: TextField(
            controller: textController,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: "主播名、房间号或平台",
            ),
            onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text("取消"),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(textController.text),
              child: const Text("搜索"),
            ),
          ],
        );
      },
    );
    textController.dispose();
    if (keyword != null) {
      controller.setSearchKeyword(keyword);
    }
  }

  Future<void> _showSortDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: const Color(0xFF1F1F1F),
          child: Obx(
            () => Padding(
              padding: EdgeInsets.all(32.w),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "排序方式",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 32.w,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  AppStyle.vGap24,
                  for (final type in HistorySortType.values)
                    ListTile(
                      autofocus: type == controller.sortType.value,
                      leading: Icon(
                        controller.sortType.value == type
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: Colors.white,
                      ),
                      title: Text(
                        type.label,
                        style: const TextStyle(color: Colors.white),
                      ),
                      onTap: () {
                        controller.setSortType(type);
                        Navigator.of(dialogContext).pop();
                      },
                    ),
                  const Divider(color: Colors.white24),
                  ListTile(
                    leading: Icon(
                      controller.sortDescending.value
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                      color: Colors.white,
                    ),
                    title: Text(
                      controller.sortDescending.value ? "降序" : "升序",
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      controller.toggleSortDirection();
                      Navigator.of(dialogContext).pop();
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Obx(() => controller.selectionMode.value
              ? _buildSelectionHeader(context)
              : _buildDefaultHeader(context)),
          AppStyle.vGap24,
          Obx(
            () => controller.selectionMode.value
                ? Padding(
                    padding: AppStyle.edgeInsetsH48,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "确认键选择或取消，长按卡片可快速进入多选",
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 22.w,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          AppStyle.vGap24,
          Expanded(
            child: Obx(() {
              if (controller.list.isEmpty) {
                return Center(
                  child: Text(
                    controller.searchKeyword.value.isEmpty
                        ? "暂无观看记录"
                        : "没有匹配的观看记录",
                    style: TextStyle(color: Colors.white54, fontSize: 28.w),
                  ),
                );
              }
              final selectionMode = controller.selectionMode.value;
              return MasonryGridView.count(
                padding: AppStyle.edgeInsetsH48,
                itemCount: controller.list.length,
                crossAxisCount: 3,
                crossAxisSpacing: 48.w,
                mainAxisSpacing: 40.w,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemBuilder: (_, i) {
                  var item = controller.list[i];
                  return Stack(
                    children: [
                      AnchorCard(
                        face: item.face,
                        name: item.userName,
                        siteId: item.siteId,
                        liveStatus: 0,
                        roomId: item.roomId,
                        onTap: selectionMode
                            ? () => controller.toggleSelection(item)
                            : null,
                        onLongSelect: () => controller.enterSelection(item.id),
                      ),
                      if (selectionMode)
                        Positioned(
                          top: 16.w,
                          right: 16.w,
                          child: Obx(() {
                            final selected =
                                controller.selectedIds.contains(item.id);
                            return Icon(
                              selected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: 44.w,
                              color: selected
                                  ? Colors.lightGreenAccent
                                  : Colors.white70,
                            );
                          }),
                        ),
                    ],
                  );
                },
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildDefaultHeader(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AppStyle.hGap48,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.arrow_back,
          text: "返回",
          autofocus: true,
          onTap: () => Get.back(),
        ),
        AppStyle.hGap32,
        Text(
          "观看记录",
          style: AppStyle.titleStyleWhite.copyWith(
            fontSize: 36.w,
            fontWeight: FontWeight.bold,
          ),
        ),
        AppStyle.hGap24,
        Obx(
          () => controller.searchKeyword.value.isEmpty
              ? const SizedBox.shrink()
              : Text(
                  "筛选：${controller.searchKeyword.value}",
                  style: TextStyle(color: Colors.white70, fontSize: 24.w),
                ),
        ),
        const Spacer(),
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.sort,
          text: "排序",
          onTap: () => _showSortDialog(context),
        ),
        AppStyle.hGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.checklist,
          text: "多选",
          onTap: () => controller.enterSelection(),
        ),
        AppStyle.hGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.search,
          text: "搜索",
          onTap: () => _editKeyword(context),
        ),
        Obx(
          () => controller.searchKeyword.value.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(left: 24.w),
                  child: HighlightButton(
                    focusNode: AppFocusNode(),
                    iconData: Icons.clear,
                    text: "清除筛选",
                    onTap: controller.clearSearchKeyword,
                  ),
                ),
        ),
        AppStyle.hGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.delete_outline_rounded,
          text: "清空",
          onTap: controller.clean,
        ),
        AppStyle.hGap48,
      ],
    );
  }

  Widget _buildSelectionHeader(BuildContext context) {
    final allSelected =
        controller.selectedIds.length == controller.list.length &&
            controller.list.isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AppStyle.hGap48,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.close,
          text: "退出多选",
          autofocus: true,
          onTap: controller.exitSelection,
        ),
        AppStyle.hGap32,
        Obx(
          () => Text(
            "已选 ${controller.selectedIds.length} 项",
            style: AppStyle.titleStyleWhite.copyWith(fontSize: 34.w),
          ),
        ),
        const Spacer(),
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: allSelected ? Icons.remove_done : Icons.select_all,
          text: allSelected ? "取消全选" : "全选",
          onTap: allSelected
              ? controller.exitSelection
              : controller.selectAllVisible,
        ),
        AppStyle.hGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.swap_horiz,
          text: "反选",
          onTap: controller.invertVisibleSelection,
        ),
        AppStyle.hGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.delete_outline,
          text: "删除选中",
          selected: controller.selectedIds.isNotEmpty,
          onTap: controller.deleteSelected,
        ),
        AppStyle.hGap48,
      ],
    );
  }
}
