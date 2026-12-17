import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/history/history_filter.dart';
import 'package:simple_live_tv_app/services/db_service.dart';

import 'package:simple_live_tv_app/app/controller/base_controller.dart';

class HistoryController extends BasePageController<History> {
  final RxString searchKeyword = "".obs;
  final RxList<History> allHistories = <History>[].obs;

  @override
  void onInit() {
    refreshData();
    super.onInit();
  }

  @override
  Future<List<History>> getData(int page, int pageSize) {
    if (page > 1) {
      return Future.value([]);
    }
    final items = DBService.instance.getHistores();
    allHistories.assignAll(items);
    return Future.value(filterHistories(items));
  }

  List<History> filterHistories(List<History> source) {
    final keyword = searchKeyword.value;
    if (keyword.trim().isEmpty) {
      return source;
    }
    return source.where((item) {
      final siteName = Sites.allSites[item.siteId]?.name ?? "";
      return historyMatchesKeyword(item, keyword, siteName: siteName);
    }).toList();
  }

  void setSearchKeyword(String value) {
    searchKeyword.value = value.trim();
    list.assignAll(filterHistories(allHistories));
  }

  void clearSearchKeyword() {
    searchKeyword.value = "";
    list.assignAll(allHistories);
  }

  void clean() async {
    var result = await Utils.showAlertDialog("确定要清空观看记录吗?", title: "清空观看记录");
    if (!result) {
      return;
    }
    await DBService.instance.historyBox.clear();
    allHistories.clear();
    list.clear();
  }

  void removeItem(History item) async {
    var result = await Utils.showAlertDialog("确定要删除此记录吗?", title: "删除记录");
    if (!result) {
      return;
    }
    await DBService.instance.historyBox.delete(item.id);
    allHistories.removeWhere((e) => e.id == item.id);
    list.removeWhere((e) => e.id == item.id);
  }
}
