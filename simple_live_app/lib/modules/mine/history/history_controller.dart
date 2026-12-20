import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/mine/history/history_filter.dart';
import 'package:simple_live_app/modules/mine/history/history_sort.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';

class HistoryController extends BasePageController<History> {
  final RoomSelectionCallback? onRoomSelected;

  HistoryController({
    this.onRoomSelected,
  });

  final TextEditingController searchEditController = TextEditingController();
  final RxString searchKeyword = "".obs;
  final RxBool searchActive = false.obs;
  final RxList<History> allHistories = <History>[].obs;

  final RxBool selectionMode = false.obs;
  final RxSet<String> selectedIds = <String>{}.obs;
  late final Rx<HistorySortType> sortType;
  late final RxBool sortDescending;

  @override
  void onInit() {
    super.onInit();
    final storage = LocalStorageService.instance;
    sortType = historySortTypeFromStorage(
      storage.getValue(LocalStorageService.kHistorySortType, ""),
    ).obs;
    sortDescending =
        storage.getValue(LocalStorageService.kHistorySortDescending, true).obs;
  }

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
    return applyView();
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

  List<History> applyView() {
    final result = sortHistories(
      filterHistories(allHistories),
      type: sortType.value,
      descending: sortDescending.value,
      siteName: (siteId) => Sites.allSites[siteId]?.name ?? siteId,
    );
    list.assignAll(result);
    pageEmpty.value = allHistories.isEmpty;
    if (selectionMode.value) {
      final visibleIds = result.map((item) => item.id).toSet();
      selectedIds.removeWhere((id) => !visibleIds.contains(id));
    }
    return result;
  }

  void setSearchActive(bool active) {
    searchActive.value = active;
    if (!active) {
      clearSearchKeyword();
    }
  }

  void setSearchKeyword(String value) {
    searchKeyword.value = value;
    applyView();
  }

  void clearSearchKeyword() {
    searchEditController.clear();
    searchKeyword.value = "";
    applyView();
  }

  void setSortType(HistorySortType type) {
    sortType.value = type;
    LocalStorageService.instance.setValue(
      LocalStorageService.kHistorySortType,
      type.name,
    );
    applyView();
  }

  void toggleSortDirection() {
    sortDescending.value = !sortDescending.value;
    LocalStorageService.instance.setValue(
      LocalStorageService.kHistorySortDescending,
      sortDescending.value,
    );
    applyView();
  }

  void enterSelection([String? id]) {
    selectionMode.value = true;
    if (id != null) {
      selectedIds.add(id);
    }
  }

  void exitSelection() {
    selectionMode.value = false;
    selectedIds.clear();
  }

  void toggleSelection(History item) {
    if (!selectionMode.value) {
      enterSelection(item.id);
      return;
    }
    if (!selectedIds.remove(item.id)) {
      selectedIds.add(item.id);
    }
  }

  void selectAllVisible() {
    selectedIds
      ..clear()
      ..addAll(list.map((item) => item.id));
  }

  void invertVisibleSelection() {
    final visibleIds = list.map((item) => item.id).toSet();
    final next = selectedIds.toSet();
    for (final id in visibleIds) {
      if (!next.remove(id)) {
        next.add(id);
      }
    }
    selectedIds
      ..clear()
      ..addAll(next);
  }

  Future<void> deleteSelected() async {
    final ids = selectedIds.toList();
    if (ids.isEmpty) {
      return;
    }
    final confirmed = await Utils.showAlertDialog(
      "确定删除选中的 ${ids.length} 条观看记录吗?",
      title: "批量删除记录",
    );
    if (!confirmed) {
      return;
    }
    await DBService.instance.historyBox.deleteAll(ids);
    final idSet = ids.toSet();
    allHistories.removeWhere((item) => idSet.contains(item.id));
    exitSelection();
    applyView();
  }

  void clean() async {
    var result = await Utils.showAlertDialog("确定要清空观看记录吗?", title: "清空观看记录");
    if (!result) {
      return;
    }
    await DBService.instance.historyBox.clear();
    allHistories.clear();
    exitSelection();
    applyView();
  }

  void removeItem(History item) async {
    await DBService.instance.historyBox.delete(item.id);
    allHistories.removeWhere((e) => e.id == item.id);
    selectedIds.remove(item.id);
    applyView();
  }
}
