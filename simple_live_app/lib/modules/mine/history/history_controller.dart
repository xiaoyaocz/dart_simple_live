import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/mine/history/history_filter.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/services/db_service.dart';

class HistoryController extends BasePageController<History> {
  final RoomSelectionCallback? onRoomSelected;

  HistoryController({
    this.onRoomSelected,
  });

  final TextEditingController searchEditController = TextEditingController();
  final RxString searchKeyword = "".obs;
  final RxBool searchActive = false.obs;
  final RxList<History> allHistories = <History>[].obs;

  @override
  void onClose() {
    searchEditController.dispose();
    super.onClose();
  }

  @override
  Future<List<History>> getData(int page, int pageSize) async {
    if (page > 1) {
      return Future.value([]);
    }
    final items = DBService.instance.getHistores();
    allHistories.assignAll(items);
    return filterHistories(items);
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

  void setSearchActive(bool active) {
    searchActive.value = active;
    if (!active) {
      clearSearchKeyword();
    }
  }

  void setSearchKeyword(String value) {
    searchKeyword.value = value;
    final result = filterHistories(allHistories);
    list.assignAll(result);
    pageEmpty.value = result.isEmpty && value.trim().isEmpty;
  }

  void clearSearchKeyword() {
    searchEditController.clear();
    searchKeyword.value = "";
    list.assignAll(allHistories);
    pageEmpty.value = allHistories.isEmpty;
  }

  void clean() async {
    var result = await Utils.showAlertDialog("确定要清空观看记录吗?", title: "清空观看记录");
    if (!result) {
      return;
    }
    await DBService.instance.historyBox.clear();
    allHistories.clear();
    list.clear();
    pageEmpty.value = true;
  }

  void removeItem(History item) async {
    await DBService.instance.historyBox.delete(item.id);
    allHistories.removeWhere((e) => e.id == item.id);
    list.removeWhere((e) => e.id == item.id);
    pageEmpty.value = list.isEmpty && searchKeyword.value.trim().isEmpty;
  }
}
