import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/modules/history/history_controller.dart';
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

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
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
                onTap: () {
                  Get.back();
                },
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
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 24.w,
                        ),
                      ),
              ),
              const Spacer(),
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
                onTap: () {
                  controller.clean();
                },
              ),
              AppStyle.hGap48,
            ],
          ),
          AppStyle.vGap48,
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
                  return AnchorCard(
                    face: item.face,
                    name: item.userName,
                    siteId: item.siteId,
                    liveStatus: 0,
                    roomId: item.roomId,
                  );
                },
              );
            }),
          ),
        ],
      ),
    );
  }
}
