// ignore_for_file: invalid_use_of_protected_member

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/platform_utils.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_sort.dart';
import 'package:simple_live_app/modules/follow_user/follow_tag_membership.dart';
import 'package:simple_live_app/modules/multi_room/multi_room_models.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/services/current_room_service.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/desktop_multi_window_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';

enum FollowGroupMode {
  liveStatus,
  platform,
}

class FollowGroupOption {
  final String id;
  final String title;
  final String? siteId;
  final int? liveStatus;

  const FollowGroupOption({
    required this.id,
    required this.title,
    this.siteId,
    this.liveStatus,
  });
}

class FollowUserController extends BasePageController<FollowUser> {
  static const int paginationThreshold = 400;
  static const double backToTopOffset = 400;
  static const String allTagId = "0";

  /// 伪标签：按直播状态自动归类，不承载成员关系
  static const String liveStatusTagId = "1";
  static const String offlineStatusTagId = "2";
  StreamSubscription<dynamic>? onUpdatedIndexedStream;
  StreamSubscription<dynamic>? onUpdatedListStream;

  var groupMode = FollowGroupMode.liveStatus.obs;
  var selectedGroupId = "all".obs;
  var selectedTagId = allTagId.obs;
  var searchKeyword = "".obs;
  RxBool get tagPanelExpanded =>
      AppSettingsController.instance.followTagPanelExpanded;
  var multiSelectMode = false.obs;
  RxSet<String> selectedMultiRoomKeys = <String>{}.obs;

  /// 批量管理模式，与“多开同屏”的临时选择状态分开。
  final RxBool batchMode = false.obs;
  final RxSet<String> selectedFollowIds = <String>{}.obs;
  late final Rx<FollowSortType> sortType;
  late final RxBool sortDescending;
  List<FollowUser> _filteredItemsCache = <FollowUser>[];

  var currentDisplayPage = 1.obs;
  var totalDisplayPages = 1.obs;
  var paginationEnabled = false.obs;
  var showBackToTop = false.obs;
  RxList<FollowUserTag> tagList = [
    FollowUserTag(id: "0", tag: "全部", userId: []),
    FollowUserTag(id: "1", tag: "直播中", userId: []),
    FollowUserTag(id: "2", tag: "未开播", userId: []),
  ].obs;

  // 用户自定义标签
  RxList<FollowUserTag> userTagList = <FollowUserTag>[].obs;

  @override
  void onInit() {
    scrollController.addListener(updateBackToTopVisibility);
    pageSize = AppSettingsController.instance.followPageSize.value;
    final storage = LocalStorageService.instance;
    sortType = followSortTypeFromStorage(
      storage.getValue(LocalStorageService.kFollowSortType, ""),
    ).obs;
    sortDescending =
        storage.getValue(LocalStorageService.kFollowSortDescending, true).obs;
    _restoreGroupSelection();
    unawaited(_loadInitialData());
    onUpdatedIndexedStream = EventBus.instance.listen(
      EventBus.kBottomNavigationBarClicked,
      (index) {
        if (index == 1) {
          scrollToTopOrRefresh();
        }
      },
    );
    onUpdatedListStream =
        FollowService.instance.updatedListStream.listen((event) {
      updateTagList();
      filterData();
    });
    super.onInit();
  }

  void updateBackToTopVisibility() {
    if (isClosed) {
      return;
    }
    if (scrollController.positions.length != 1) {
      showBackToTop.value = false;
      return;
    }
    final position = scrollController.position;
    showBackToTop.value =
        position.hasPixels && position.pixels >= backToTopOffset;
  }

  void scrollBackToTop() {
    if (scrollController.positions.length != 1 ||
        !scrollController.position.hasPixels ||
        scrollController.offset <= 0) {
      return;
    }
    scrollToTopOrRefresh();
  }

  Future<void> _loadInitialData() async {
    await refreshData(forceStatus: false);
    if (AppSettingsController.instance.followRefreshOnEnter.value &&
        FollowService.instance.followList.isNotEmpty) {
      unawaited(
        FollowService.instance.startUpdateStatus(force: false).then((_) {
          filterData();
        }),
      );
    }
  }

  void _restoreGroupSelection() {
    final settings = AppSettingsController.instance;
    groupMode.value = settings.followGroupMode.value == "platform"
        ? FollowGroupMode.platform
        : FollowGroupMode.liveStatus;
    selectedGroupId.value = settings.followSelectedGroupId.value;
  }

  @override
  Future refreshData({bool forceStatus = true}) async {
    pageSize = AppSettingsController.instance.followPageSize.value;
    await FollowService.instance.loadData(
      updateStatus: forceStatus,
      forceUpdateStatus: forceStatus,
    );
    updateTagList();
    filterData();
  }

  @override
  Future<List<FollowUser>> getData(int page, int pageSize) async {
    final items = _buildFilteredList();
    final start = (page - 1) * pageSize;
    if (start >= items.length) {
      return Future.value([]);
    }
    final end = (start + pageSize).clamp(0, items.length).toInt();
    return items.sublist(start, end);
  }

  void updateTagList() {
    userTagList.assignAll(FollowService.instance.followTagList);
    tagList.value = tagList.take(3).toList();
    for (var i in userTagList) {
      if (!tagList.contains(i)) {
        tagList.add(i);
      }
    }
    if (!filterTagOptions.any((tag) => tag.id == selectedTagId.value)) {
      selectedTagId.value = allTagId;
    }
  }

  void filterData() {
    final items = _buildFilteredList();
    _filteredItemsCache = items;
    if (batchMode.value) {
      final visibleIds = items.map((item) => item.id).toSet();
      selectedFollowIds.removeWhere((id) => !visibleIds.contains(id));
    }
    _rebuildPagedList(items);
    pageEmpty.value = items.isEmpty;
  }

  void _rebuildPagedList(List<FollowUser> items) {
    pageSize = AppSettingsController.instance.followPageSize.value;
    paginationEnabled.value = items.length > paginationThreshold;
    if (!paginationEnabled.value) {
      currentDisplayPage.value = 1;
      totalDisplayPages.value = 1;
      currentPage = items.isEmpty ? 1 : 2;
      canLoadMore.value = false;
      list.assignAll(items);
      _scrollToCurrentRoom(_currentRoomIndexIn(items), items.length);
      _requestVisiblePreviews(items);
      return;
    }

    final maxPageSize = ((items.length / 2).floor() + 1).clamp(2, items.length);
    final effectivePageSize = pageSize.clamp(2, maxPageSize).toInt();
    if (effectivePageSize != pageSize) {
      pageSize = effectivePageSize;
      AppSettingsController.instance.setFollowPageSize(effectivePageSize);
    }
    totalDisplayPages.value =
        (items.length / effectivePageSize).ceil().clamp(1, items.length);
    if (currentDisplayPage.value > totalDisplayPages.value) {
      currentDisplayPage.value = totalDisplayPages.value;
    }
    if (currentDisplayPage.value < 1) {
      currentDisplayPage.value = 1;
    }
    final start = (currentDisplayPage.value - 1) * effectivePageSize;
    final end = (start + effectivePageSize).clamp(0, items.length).toInt();
    list.assignAll(items.sublist(start, end));
    currentPage = currentDisplayPage.value;
    canLoadMore.value = false;
    final currentIndex = _currentRoomIndexIn(list);
    _scrollToCurrentRoom(currentIndex, list.length);
    _requestVisiblePreviews(list.toList());
  }

  List<FollowUser> get currentPageTargets => list.toList();

  String get currentRefreshScopeKey {
    final mode =
        groupMode.value == FollowGroupMode.platform ? "platform" : "live";
    return "${currentDisplayPage.value}:${selectedTagId.value}:${selectedGroupId.value}:$mode";
  }

  List<FollowUserTag> get filterTagOptions => [
        tagList.firstWhere(
          (tag) => tag.id == allTagId,
          orElse: () => tagList.first,
        ),
        ...userTagList,
      ];

  FollowUserTag get selectedTagOption => filterTagOptions.firstWhere(
        (tag) => tag.id == selectedTagId.value,
        orElse: () => filterTagOptions.first,
      );

  String get selectedTagName => selectedTagOption.tag;

  String get refreshTagLabel =>
      selectedTagId.value == allTagId ? "全部" : selectedTagName;

  Future<void> refreshCurrentPageStatus() async {
    final pageItems =
        paginationEnabled.value ? currentPageTargets : _buildFilteredList();
    await FollowService.instance.refreshSelectedStatus(
      FollowService.instance.buildPageFrontTargets(pageItems),
      force: true,
      scope: FollowRefreshScope.page(
        scopeKey: FollowService.instance.buildPageRefreshScopeKey(
          currentRefreshScopeKey,
        ),
      ),
    );
    filterData();
  }

  Future<void> refreshAllStatus() async {
    final selectedTag = selectedTagOption;
    final isAll = selectedTag.id == allTagId;
    await FollowService.instance.refreshSelectedStatus(
      _buildSelectedTagList(),
      force: true,
      scope: isAll
          ? const FollowRefreshScope.all()
          : FollowRefreshScope.tag(
              tagId: selectedTag.id,
              tagName: selectedTag.tag,
            ),
    );
    filterData();
  }

  void goToNextPage() {
    if (!paginationEnabled.value ||
        currentDisplayPage.value >= totalDisplayPages.value) {
      return;
    }
    currentDisplayPage.value += 1;
    filterData();
  }

  void goToPreviousPage() {
    if (!paginationEnabled.value || currentDisplayPage.value <= 1) {
      return;
    }
    currentDisplayPage.value -= 1;
    filterData();
  }

  int _currentRoomIndexIn(List<FollowUser> items) {
    final currentKey = CurrentRoomService.instance.currentKey;
    if (currentKey.isEmpty) {
      return -1;
    }
    return items
        .indexWhere((item) => "${item.siteId}_${item.roomId}" == currentKey);
  }

  void _scrollToCurrentRoom(int index, int visibleCount) {
    if (index < 0 || index >= visibleCount) {
      return;
    }
    Future.delayed(const Duration(milliseconds: 80), () {
      if (!scrollController.hasClients) {
        return;
      }
      final targetOffset = (index * 132.0).clamp(
        0.0,
        scrollController.position.maxScrollExtent,
      );
      scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
    });
  }

  List<FollowUser> _distinctFollowUsers(Iterable<FollowUser> items) {
    final result = <FollowUser>[];
    final seenIds = <String>{};
    for (final item in items) {
      final id = item.id.trim().isNotEmpty
          ? item.id.trim()
          : "${item.siteId}_${item.roomId}";
      if (seenIds.add(id)) {
        result.add(item);
      }
    }
    return result;
  }

  List<FollowGroupOption> get groupOptions {
    final options = <FollowGroupOption>[
      const FollowGroupOption(id: "all", title: "全部"),
    ];
    if (groupMode.value == FollowGroupMode.liveStatus) {
      options.addAll(const [
        FollowGroupOption(id: "live", title: "直播中", liveStatus: 2),
        FollowGroupOption(id: "not_live", title: "未开播", liveStatus: 1),
      ]);
    } else {
      final siteIds =
          _buildSelectedTagList().map((item) => item.siteId).toSet().toList();
      final siteSort = Sites.supportSites.map((site) => site.id).toList();
      siteIds.sort((a, b) {
        final aIndex = siteSort.indexOf(a);
        final bIndex = siteSort.indexOf(b);
        if (aIndex < 0 && bIndex < 0) {
          return a.compareTo(b);
        }
        if (aIndex < 0) {
          return 1;
        }
        if (bIndex < 0) {
          return -1;
        }
        return aIndex.compareTo(bIndex);
      });
      for (final siteId in siteIds) {
        final site = Sites.allSites[siteId];
        options.add(
          FollowGroupOption(
            id: "site:$siteId",
            title: site?.name ?? siteId,
            siteId: siteId,
          ),
        );
      }
    }
    return options;
  }

  List<FollowUser> _filterBySelectedGroup() {
    FollowGroupOption? selected;
    for (final option in groupOptions) {
      if (option.id == selectedGroupId.value) {
        selected = option;
        break;
      }
    }
    final source = _buildSelectedTagList();
    if (selected == null || selected.id == "all") {
      selectedGroupId.value = "all";
      return FollowService.instance.sortFollowUsers(
        _distinctFollowUsers(source),
      );
    }
    final liveStatus = selected.liveStatus;
    if (liveStatus != null) {
      final expectedStatus = liveStatus == 1 ? {0, 1} : {liveStatus};
      return FollowService.instance.sortFollowUsers(
        _distinctFollowUsers(
          source
              .where((item) => expectedStatus.contains(item.liveStatus.value)),
        ),
      );
    }
    final siteId = selected.siteId;
    if (siteId != null) {
      return FollowService.instance.sortFollowUsers(
        _distinctFollowUsers(source.where((item) => item.siteId == siteId)),
      );
    }
    return FollowService.instance.sortFollowUsers(
      _distinctFollowUsers(source),
    );
  }

  List<FollowUser> _buildFilteredList() {
    Iterable<FollowUser> items = _filterBySelectedGroup();
    if (AppSettingsController.instance.followOnlyLive.value) {
      items = items.where((item) => item.liveStatus.value == 2);
    }
    final keyword = searchKeyword.value.trim().toLowerCase();
    if (keyword.isNotEmpty) {
      items = items.where(
        (item) => item.userName.toLowerCase().contains(keyword),
      );
    }
    final lastWatchedAt = _buildLastWatchedMap();
    return sortFollowUsers(
      _distinctFollowUsers(items),
      type: sortType.value,
      descending: sortDescending.value,
      siteName: (siteId) => Sites.allSites[siteId]?.name ?? siteId,
      lastWatchedAt: (id) => lastWatchedAt[id],
    );
  }

  Map<String, DateTime> _buildLastWatchedMap() {
    final result = <String, DateTime>{};
    for (final history in DBService.instance.historyBox.values) {
      final current = result[history.id];
      if (current == null || history.updateTime.isAfter(current)) {
        result[history.id] = history.updateTime;
      }
    }
    return result;
  }

  List<FollowUser> _buildSelectedTagList() {
    final source = FollowService.instance.followList;
    final selectedTag = selectedTagOption;
    if (selectedTag.id == allTagId) {
      return FollowService.instance.sortFollowUsers(
        _distinctFollowUsers(source),
      );
    }
    final memberIds = selectedTag.userId.toSet();
    return FollowService.instance.sortFollowUsers(
      _distinctFollowUsers(
        source.where((item) => memberIds.contains(item.id)),
      ),
    );
  }

  void setSelectedTag(FollowUserTag tag) {
    selectedTagId.value = tag.id;
    currentDisplayPage.value = 1;
    filterData();
    _jumpToTop();
  }

  void setSearchKeyword(String value) {
    searchKeyword.value = value.trim();
    currentDisplayPage.value = 1;
    filterData();
    _jumpToTop();
  }

  void clearSearchKeyword() {
    if (searchKeyword.value.isEmpty) {
      return;
    }
    searchKeyword.value = "";
    currentDisplayPage.value = 1;
    filterData();
    _jumpToTop();
  }

  void _requestVisiblePreviews(List<FollowUser> items) {
    if (items.isEmpty ||
        !AppSettingsController.instance.followShowLiveCover.value) {
      return;
    }
    unawaited(FollowService.instance.refreshVisiblePreviews(items));
  }

  void setDisplayStyle(String value) {
    AppSettingsController.instance.setFollowDisplayStyle(value);
    filterData();
  }

  void setFollowSortType(FollowSortType type) {
    sortType.value = type;
    sortDescending.value = type.defaultDescending;
    final storage = LocalStorageService.instance;
    storage.setValue(LocalStorageService.kFollowSortType, type.name);
    storage.setValue(
      LocalStorageService.kFollowSortDescending,
      sortDescending.value,
    );
    currentDisplayPage.value = 1;
    filterData();
    _jumpToTop();
  }

  void toggleFollowSortDirection() {
    sortDescending.value = !sortDescending.value;
    LocalStorageService.instance.setValue(
      LocalStorageService.kFollowSortDescending,
      sortDescending.value,
    );
    currentDisplayPage.value = 1;
    filterData();
    _jumpToTop();
  }

  void setOnlyLive(bool value) {
    AppSettingsController.instance.setFollowOnlyLive(value);
    currentDisplayPage.value = 1;
    filterData();
    _jumpToTop();
  }

  void setRefreshOnEnter(bool value) {
    AppSettingsController.instance.setFollowRefreshOnEnter(value);
  }

  void setShowLiveCover(bool value) {
    AppSettingsController.instance.setFollowShowLiveCover(value);
    filterData();
  }

  void setGroupMode(FollowGroupMode mode) {
    groupMode.value = mode;
    selectedGroupId.value = "all";
    _saveGroupSelection();
    filterData();
    _jumpToTop();
  }

  void setGroupOption(FollowGroupOption option) {
    selectedGroupId.value = option.id;
    _saveGroupSelection();
    filterData();
    _jumpToTop();
  }

  void _saveGroupSelection() {
    AppSettingsController.instance.setFollowGroupSelection(
      mode: groupMode.value == FollowGroupMode.platform
          ? "platform"
          : "liveStatus",
      groupId: selectedGroupId.value,
    );
  }

  void toggleTagPanel() {
    AppSettingsController.instance
        .setFollowTagPanelExpanded(!tagPanelExpanded.value);
  }

  /// 切换筛选后内容整组替换，停留在原滚动位置只会停在新内容半途。
  void _jumpToTop() {
    if (scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
  }

  void removeItem(FollowUser item) async {
    var result =
        await Utils.showAlertDialog("确定要取消关注${item.userName}吗?", title: "取消关注");
    if (!result) {
      return;
    }
    await FollowService.instance.deleteFollows([item.id]);
    // #163 取消关注后仅本地移除，不再触发全量开播状态刷新，避免频繁请求触发风控
    await refreshData(forceStatus: false);
  }

  void updateItem(FollowUser item) {
    FollowService.instance.addFollow(item);
  }

  bool isSelectedForMultiRoom(FollowUser item) {
    return selectedMultiRoomKeys.contains(item.id);
  }

  void toggleMultiSelectMode() {
    if (!PlatformUtils.supportsInlineMultiRoom) {
      return;
    }
    multiSelectMode.value = !multiSelectMode.value;
    if (multiSelectMode.value) {
      exitBatchMode();
    } else {
      selectedMultiRoomKeys.clear();
    }
  }

  void toggleMultiRoomItem(FollowUser item) {
    if (!PlatformUtils.supportsInlineMultiRoom) {
      return;
    }
    if (item.liveStatus.value != 2) {
      SmartDialog.showToast("只能选择直播中的关注");
      return;
    }
    if (selectedMultiRoomKeys.contains(item.id)) {
      selectedMultiRoomKeys.remove(item.id);
      return;
    }
    selectedMultiRoomKeys.add(item.id);
  }

  void openSelectedMultiRooms() async {
    if (!PlatformUtils.supportsInlineMultiRoom) {
      SmartDialog.showToast("当前移动端版本已关闭多开同屏");
      return;
    }
    final selected = list
        .where((item) =>
            selectedMultiRoomKeys.contains(item.id) &&
            item.liveStatus.value == 2 &&
            Sites.allSites.containsKey(item.siteId))
        .map(MultiRoomItem.fromFollow)
        .toList();
    if (selected.length < 2) {
      SmartDialog.showToast("至少选择 2 个直播中的关注");
      return;
    }
    if (await DesktopMultiWindowService.openRooms(selected)) {
      return;
    }
    AppNavigator.toMultiRoom(selected);
  }

  void enterBatchMode([String? followId]) {
    if (multiSelectMode.value) {
      multiSelectMode.value = false;
      selectedMultiRoomKeys.clear();
    }
    batchMode.value = true;
    if (followId != null) {
      selectedFollowIds.add(followId);
    }
  }

  void exitBatchMode() {
    batchMode.value = false;
    selectedFollowIds.clear();
  }

  void toggleBatchSelection(FollowUser item) {
    if (!batchMode.value) {
      enterBatchMode(item.id);
      return;
    }
    if (!selectedFollowIds.remove(item.id)) {
      selectedFollowIds.add(item.id);
    }
  }

  void selectAllFiltered() {
    selectedFollowIds
      ..clear()
      ..addAll(_filteredItemsCache.map((item) => item.id));
  }

  void invertFilteredSelection() {
    final visibleIds = _filteredItemsCache.map((item) => item.id).toSet();
    final next = selectedFollowIds.toSet();
    for (final id in visibleIds) {
      if (!next.remove(id)) {
        next.add(id);
      }
    }
    selectedFollowIds
      ..clear()
      ..addAll(next);
  }

  int get filteredCount => _filteredItemsCache.length;

  List<FollowUserTag> tagsOfFollow(String followId) {
    return FollowService.instance.getTagsForFollow(followId);
  }

  /// 批量增量修改标签。未出现在 [addTagIds]/[removeTagIds] 中的标签保持原状，
  /// 这样多选主播原本不同的标签不会被一个统一集合覆盖。
  Future<void> batchUpdateTags({
    required Set<String> addTagIds,
    required Set<String> removeTagIds,
  }) async {
    final ids = selectedFollowIds.toList();
    if (ids.isEmpty) {
      return;
    }
    for (final tagId in addTagIds) {
      await FollowService.instance.addFollowsToTag(ids, tagId);
    }
    for (final tagId in removeTagIds) {
      await FollowService.instance.removeFollowsFromTag(ids, tagId);
    }
    updateTagList();
    filterData();
    SmartDialog.showToast("已更新 ${ids.length} 个关注的标签");
  }

  Future<void> batchSetTags(Set<String> tagIds) async {
    final ids = selectedFollowIds.toList();
    if (ids.isEmpty) {
      return;
    }
    await FollowService.instance.setFollowTagIds(ids, tagIds);
    updateTagList();
    filterData();
    SmartDialog.showToast("已更新 ${ids.length} 个关注的标签");
  }

  Future<void> batchSetSpecial(bool value) async {
    final ids = selectedFollowIds.toList();
    if (ids.isEmpty) {
      return;
    }
    await FollowService.instance.setSpecialFollowForIds(ids, value);
    filterData();
    SmartDialog.showToast(value ? "已批量设为特别关注" : "已取消特别关注");
  }

  Future<void> batchUnfollow() async {
    final ids = selectedFollowIds.toList();
    if (ids.isEmpty) {
      return;
    }
    final confirmed = await Utils.showAlertDialog(
      "确定取消选中的 ${ids.length} 个关注吗？本地关注和标签关系都会移除。",
      title: "批量取消关注",
    );
    if (!confirmed) {
      return;
    }
    await FollowService.instance.deleteFollows(ids);
    exitBatchMode();
    await refreshData(forceStatus: false);
    SmartDialog.showToast("已取消 ${ids.length} 个关注");
  }

  void toggleSpecialFollow(FollowUser item) async {
    await FollowService.instance.updateSpecialFollow(
      item,
      !item.isSpecialFollow,
    );
    filterData();
  }

  Future<void> openFollowRoom(FollowUser item) async {
    final resolved =
        await FollowService.instance.resolveFollowBeforeEnter(item);
    final site = Sites.allSites[resolved.siteId];
    if (site == null) {
      return;
    }
    AppNavigator.toLiveRoomDetail(
      site: site,
      roomId: resolved.roomId,
    );
  }

  // 修改item的标签。单选标签弹窗采用替换语义；多标签批量编辑走 batchSetTags。
  Future<void> setItemTag(FollowUser item, FollowUserTag targetTag) async {
    final targetIds = targetTag.id == allTagId || _isPseudoTagId(targetTag.id)
        ? <String>{}
        : <String>{targetTag.id};
    await FollowService.instance.setFollowTagIds([item.id], targetIds);
    updateTagList();
    filterData();
  }

  /// 把一批关注加入目标标签（标签管理里的"添加关注"入口）。
  /// 分层校验：目标标签必须存在且不是伪标签（直播中/未开播）、
  /// 关注必须真实存在、已在目标标签内的自动跳过、成员唯一。
  /// 返回 (实际加入数, 已在标签内跳过数)。
  Future<(int, int)> moveFollowsToTag(
    List<String> followIds,
    FollowUserTag targetTag,
  ) async {
    if (_isPseudoTagId(targetTag.id)) {
      SmartDialog.showToast("该标签按直播状态自动归类，不能手动添加关注");
      return (0, 0);
    }
    final target = FollowService.instance.followTagList
        .firstWhereOrNull((tag) => tag.id == targetTag.id);
    if (target == null) {
      SmartDialog.showToast("目标标签不存在");
      return (0, 0);
    }

    final existingIds = target.userId.toSet();
    final validIds = followIds
        .where((id) => DBService.instance.followBox.containsKey(id))
        .toSet();
    final skipped = validIds.where(existingIds.contains).length;
    final addedIds = validIds.difference(existingIds);
    await FollowService.instance.addFollowsToTag(addedIds, target.id);
    updateTagList();
    filterData();
    return (addedIds.length, skipped);
  }

  /// 合并标签：把 source 的全部成员移入 target 后删除 source。
  /// 仅用户自定义标签可参与合并；成员关系与关注项的标签字段同步修正。
  Future<void> mergeTag(FollowUserTag source, FollowUserTag target) async {
    if (source.id == target.id) {
      SmartDialog.showToast("不能合并到自身");
      return;
    }
    if (_isPseudoTagId(source.id) || _isPseudoTagId(target.id)) {
      SmartDialog.showToast("系统标签不能参与合并");
      return;
    }
    FollowUserTag? tar;
    for (final t in tagList) {
      if (t.id == target.id) {
        tar = t;
        break;
      }
    }
    if (tar == null) {
      SmartDialog.showToast("目标标签不存在");
      return;
    }
    var moved = 0;
    final affectedIds = source.userId.toSet();
    for (final id in source.userId) {
      if (!tar.userId.contains(id)) {
        tar.userId.add(id);
        moved += 1;
      }
    }
    updateTag(tar);
    final follows = affectedIds
        .map((id) => DBService.instance.followBox.get(id))
        .nonNulls
        .toList();
    FollowTagMembership.syncPrimaryTagNames(
      follows,
      FollowService.instance.followTagList,
    );
    await DBService.instance.addFollows(follows);
    // 成员已全部移出，清空并删除源标签
    source.userId.clear();
    updateTag(source);
    await FollowService.instance.delFollowUserTag(source);
    if (selectedTagId.value == source.id) {
      selectedTagId.value = allTagId;
    }
    updateTagList();
    filterData();
    SmartDialog.showToast(
      "已将「${source.tag}」合并到「${tar.tag}」（移入 $moved 个关注）",
    );
  }

  bool _isPseudoTagId(String id) =>
      id == allTagId || id == liveStatusTagId || id == offlineStatusTagId;

  Future<void> removeTag(FollowUserTag tag) async {
    final memberIds = tag.userId.toList();
    await FollowService.instance.removeFollowsFromTag(memberIds, tag.id);
    await FollowService.instance.delFollowUserTag(tag);
    if (selectedTagId.value == tag.id) {
      selectedTagId.value = allTagId;
    }
    updateTagList();
    filterData();
    Log.i('删除tag${tag.tag}');
  }

  Future<bool> addTag(String tag) async {
    final success = await FollowService.instance.addFollowUserTag(tag);
    if (success) {
      updateTagList();
    }
    return success;
  }

  /// 创建标签并返回最新实体，供批量标签弹窗在不关闭弹窗的情况下追加选项。
  Future<FollowUserTag?> createTag(String tagName) async {
    final name = tagName.trim();
    if (!await addTag(name)) {
      return null;
    }
    for (final tag in FollowService.instance.followTagList) {
      if (tag.tag == name) {
        return tag;
      }
    }
    return null;
  }

  void updateTag(FollowUserTag followUserTag) {
    if (followUserTag.tag == '全部') {
      return;
    }
    FollowService.instance.updateFollowUserTag(followUserTag);
  }

  Future<void> updateTagName(
      FollowUserTag followUserTag, String newTagName) async {
    // 未操作
    if (followUserTag.tag == newTagName) {
      return;
    }
    // 避免重名
    if (tagList.any((item) => item.tag == newTagName)) {
      SmartDialog.showToast("标签名重复，修改失败");
      return;
    }
    // 限制长度
    final String trimmedName = newTagName.trim();
    if (trimmedName.isEmpty) {
      SmartDialog.showToast("标签名不能为空，修改失败");
      return;
    }
    if (trimmedName.length > 8) {
      SmartDialog.showToast("标签名长度不能超过8个字符，修改失败");
      return;
    }
    final FollowUserTag newTag = followUserTag.copyWith(tag: trimmedName);
    updateTag(newTag);
    final follows = newTag.userId
        .map((id) => DBService.instance.followBox.get(id))
        .nonNulls
        .toList();
    FollowTagMembership.syncPrimaryTagNames(
      follows,
      FollowService.instance.followTagList,
    );
    await DBService.instance.addFollows(follows);
    SmartDialog.showToast("标签名修改成功");
    updateTagList();
    filterData();
  }

  // 调整标签顺序
  void updateTagOrder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1; // 处理索引调整
    final item = userTagList.removeAt(oldIndex);
    userTagList.insert(newIndex, item);
    tagList.value = tagList.take(3).toList();
    tagList.addAll(userTagList);
    DBService.instance.updateFollowTagOrder(userTagList);
  }

  @override
  void onClose() {
    scrollController.removeListener(updateBackToTopVisibility);
    onUpdatedIndexedStream?.cancel();
    onUpdatedListStream?.cancel();
    super.onClose();
  }
}
