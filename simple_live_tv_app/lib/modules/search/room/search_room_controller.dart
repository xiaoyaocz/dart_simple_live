import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get_rx/src/rx_types/rx_types.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/base_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/hot_live/hot_live_controller.dart';

class SearchRoomController extends BasePageController<LiveRoomItemExt> {
  final String keyword;
  SearchRoomController(this.keyword);
  var siteId = Constant.kBiliBili.obs;
  var site = Sites.allSites[Constant.kBiliBili]!;

  @override
  void onInit() {
    scrollController.addListener(scrollListener);
    refreshData();
    super.onInit();
  }

  void scrollListener() {
    if (scrollController.position.pixels >=
        (scrollController.position.maxScrollExtent - 100.w)) {
      loadData();
    }
  }

  void setSite(String id) {
    siteId.value = id;
    site = Sites.allSites[id]!;
    refreshData();
  }

  @override
  Future<List<LiveRoomItemExt>> getData(int page, int pageSize) async {
    if (site.id == Constant.kDouyin && page == 1) {
      // 支持直接输入抖音房间号或 live.douyin.com 链接解析
      var trimmed = keyword.trim();
      var match = RegExp(r'live\.douyin\.com/(\d+)').firstMatch(trimmed);
      var directId = match?.group(1) ??
          (RegExp(r'^\d{6,20}$').hasMatch(trimmed) ? trimmed : null);
      if (directId != null) {
        var detail = await site.liveSite.getRoomDetail(roomId: directId);
        return [
          LiveRoomItemExt(
            roomId: detail.roomId,
            title: detail.title,
            cover: detail.cover,
            userName: detail.userName,
            online: detail.online,
          )
        ];
      }
    }

    var result = await site.liveSite.searchRooms(keyword, page: page);
    if (site.id == Constant.kDouyin && page == 1 && result.items.isEmpty) {
      SmartDialog.showToast("抖音网页搜索已受限，请输入房间号或直播间链接，或前往热门/类目观看");
    }

    return result.items
        .map((e) => LiveRoomItemExt(
              roomId: e.roomId,
              title: e.title,
              cover: e.cover,
              userName: e.userName,
              online: e.online,
            ))
        .toList();
  }

  @override
  void onClose() {
    scrollController.removeListener(scrollListener);
    super.onClose();
  }
}
