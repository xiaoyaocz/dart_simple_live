import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/controller/base_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_sort.dart'
    as follow_sort;
import 'package:simple_live_tv_app/modules/follow_user/follow_tag_membership.dart';
import 'package:simple_live_tv_app/services/current_room_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

class FollowUserService extends BasePageController<FollowUser> {
  static const String allTagName = "全部";
  static const Duration updateStatusCooldown = Duration(seconds: 10);
  static const Duration refreshProgressCompletionHold = Duration(seconds: 2);
  static const int paginationThreshold = 400;

  /// 超大关注量阈值：进度条、落盘等高频动作需要降频
  static const int hugeRefreshTaskThreshold = 500;
  static const String _refreshTaskStateStorageKey =
      LocalStorageService.kFollowRefreshTaskState;
  static const String _refreshTaskTargetsStorageKey =
      LocalStorageService.kFollowRefreshTaskTargets;

  static FollowUserService get instance => Get.find<FollowUserService>();

  StreamSubscription<dynamic>? subscription;
  RxList<FollowUser> allList = RxList<FollowUser>();
  RxList<FollowUser> livingList = RxList<FollowUser>();

  /// 首页专用只读快照：与分页状态解耦，发布时整体替换
  RxList<FollowUser> homeList = RxList<FollowUser>();

  /// 视图修订号：任何一次发布都会 +1，供页面 Obx 订阅
  var dataRevision = 0.obs;

  /// 发布节流窗口：刷新时避免每条状态都重建整张网格
  static const Duration publishInterval = Duration(milliseconds: 250);
  DateTime? _lastPublishAt;

  /// 刷新任务落盘节流窗口：大关注量时逐条全量写盘会拖垮主线程
  static const Duration persistInterval = Duration(seconds: 2);
  DateTime? _lastPersistAt;

  /// 首页网格只展示前若干条，与关注页分页状态解耦
  static const int homeListLimit = 60;

  /// 自定义标签列表（Hive 实体，与手机端 FollowUserTag 对齐）
  RxList<FollowUserTag> followTagList = RxList<FollowUserTag>();
  final Set<String> _previewRefreshingKeys = <String>{};
  var searchKeyword = "".obs;
  var selectedTagName = allTagName.obs;
  var currentDisplayPage = 1.obs;
  var totalDisplayPages = 1.obs;
  var paginationEnabled = false.obs;
  var updating = false.obs;
  var refreshProgress = const FollowRefreshProgress.idle().obs;

  /// 列表排序与批量选择状态
  late final Rx<follow_sort.FollowSortType> sortType;
  late final RxBool sortDescending;
  final RxBool batchMode = false.obs;
  final RxSet<String> selectedFollowIds = <String>{}.obs;
  Map<String, DateTime> _lastWatchedMap = {};
  List<FollowUser> _lastPublishedDisplay = const [];

  Timer? updateTimer;
  Timer? _refreshProgressResetTimer;
  bool needUpdate = true;
  int _updateGeneration = 0;
  DateTime? _lastUpdateStatusStartedAt;
  DateTime? _lastEnterRefreshAt;
  bool _enterRefreshInFlight = false;
  bool _forceNextStatusRefresh = false;
  bool _startupRefreshInFlight = false;

  FollowUserService() {
    pageSize = AppSettingsController.kFollowPageSizeDefault;
  }

  @override
  void onInit() {
    final storage = LocalStorageService.instance;
    sortType = follow_sort
        .followSortTypeFromStorage(
          storage.getValue(LocalStorageService.kFollowSortType, ""),
        )
        .obs;
    sortDescending =
        storage.getValue(LocalStorageService.kFollowSortDescending, true).obs;

    subscription = EventBus.instance.listen(Constant.kUpdateFollow, (p0) {
      needUpdate = false;
      refreshData(forceStatus: false);
    });

    initTagListWithMigration();
    final initialLoad =
        list.isEmpty ? refreshData(forceStatus: false) : Future<void>.value();
    unawaited(initialLoad.whenComplete(_refreshOnHomeStartup));
    if (list.isNotEmpty) {
      unawaited(_refreshOnHomeStartup());
    }
    initTimer();
    super.onInit();
  }

  /// 加载标签实体，并把旧版本"仅存于 FollowUser.tag 字符串"的标签迁移为实体
  Future<void> initTagListWithMigration() async {
    followTagList.assignAll(DBService.instance.getFollowTagList());
    final follows = DBService.instance.getFollowList();
    final existingNames = followTagList.map((tag) => tag.tag.trim()).toSet();
    bool migrated = false;
    for (final item in follows) {
      final tagName = item.tag.trim();
      if (tagName.isEmpty ||
          tagName == allTagName ||
          existingNames.contains(tagName)) {
        continue;
      }
      await DBService.instance.addFollowTag(tagName);
      existingNames.add(tagName);
      migrated = true;
    }
    if (migrated) {
      followTagList.assignAll(DBService.instance.getFollowTagList());
    }
    // 把实体里的成员关系补全到实体 userId 列表（旧数据只有字符串冗余）
    final membersByTagName = <String, Set<String>>{};
    for (final item in follows) {
      final tagName = item.tag.trim();
      if (tagName.isEmpty || tagName == allTagName) {
        continue;
      }
      membersByTagName.putIfAbsent(tagName, () => <String>{}).add(item.id);
    }
    for (final tag in followTagList) {
      final memberIds = membersByTagName[tag.tag.trim()];
      if (memberIds == null || memberIds.isEmpty) {
        continue;
      }
      final existing = tag.userId.toSet();
      var changed = false;
      for (final id in memberIds) {
        if (existing.add(id)) {
          tag.userId.add(id);
          changed = true;
        }
      }
      if (changed) {
        await DBService.instance.updateFollowTag(tag);
      }
    }
  }

  /// Load local follows immediately, then perform one status refresh before
  /// the home page is shown when periodic automatic refresh is enabled.
  Future<void> _refreshOnHomeStartup() async {
    if (_startupRefreshInFlight ||
        !AppSettingsController.instance.autoUpdateFollowEnable.value) {
      return;
    }
    loadLocalList();
    if (allList.isEmpty || updating.value) {
      return;
    }
    _startupRefreshInFlight = true;
    try {
      await _startAutomaticRefresh();
    } finally {
      _startupRefreshInFlight = false;
    }
  }

  Future<void> refreshImmediatelyIfAutomaticEnabled() {
    return _refreshOnHomeStartup();
  }

  void initTimer() {
    updateTimer?.cancel();
    if (AppSettingsController.instance.autoUpdateFollowEnable.value) {
      updateTimer = Timer.periodic(
        Duration(
          minutes:
              AppSettingsController.instance.autoUpdateFollowDuration.value,
        ),
        (_) {
          if (updating.value) {
            // 撞上未完成的上一轮：短延迟重试而不是整轮丢弃
            Log.i("自动刷新撞上一轮未完成任务，60秒后重试");
            unawaited(
              Future<void>.delayed(const Duration(minutes: 1), () {
                if (!updating.value &&
                    AppSettingsController
                        .instance.autoUpdateFollowEnable.value) {
                  Log.i("重试自动刷新");
                  unawaited(_startAutomaticRefresh());
                }
              }),
            );
            return;
          }
          Log.i("Update Follow Timer");
          unawaited(_startAutomaticRefresh());
        },
      );
    } else {
      updateTimer = null;
    }
  }

  Future<void> _startAutomaticRefresh() async {
    loadLocalList();
    final targets = _buildRefreshTargets(allList);
    if (targets.isEmpty) {
      return;
    }
    await startUpdateStatus(
      targets,
      force: false,
      scope: const FollowRefreshScope.all(automatic: true),
    );
  }

  void loadLocalList() {
    pageSize = AppSettingsController.instance.followPageSize.value;
    _lastWatchedMap = {
      for (final item in DBService.instance.historyBox.values)
        item.id: item.updateTime,
    };
    allList.assignAll(
      _sortFollowUsers(
          _distinctFollowUsers(DBService.instance.getFollowList())),
    );
    _validateSelectedTag();
    publishView(force: true, sortAll: false);
    if (allList.isEmpty) {
      updating.value = false;
    }
  }

  Future<void> onFollowPageEntered() async {
    loadLocalList();
    final now = DateTime.now();
    final shouldRefresh =
        AppSettingsController.instance.followRefreshOnEnter.value &&
            allList.isNotEmpty &&
            !updating.value &&
            !_enterRefreshInFlight &&
            (_lastEnterRefreshAt == null ||
                now.difference(_lastEnterRefreshAt!) >=
                    BasePageController.refreshCooldown);
    if (shouldRefresh) {
      _lastEnterRefreshAt = now;
      _enterRefreshInFlight = true;
      final refreshFuture = startUpdateStatus(
        _buildRefreshTargets(allList),
        force: false,
        scope: const FollowRefreshScope.all(automatic: true),
      );
      // Keep rapid route rebuilds from launching a second full refresh.
      unawaited(
        refreshFuture.whenComplete(() => _enterRefreshInFlight = false),
      );
    }
  }

  @override
  Future refreshData({bool forceStatus = true}) async {
    pageSize = AppSettingsController.instance.followPageSize.value;
    _forceNextStatusRefresh = forceStatus;
    await super.refreshData();
  }

  @override
  Future<List<FollowUser>> getData(int page, int pageSize) async {
    if (page == 1) {
      loadLocalList();
      if (needUpdate && _forceNextStatusRefresh) {
        unawaited(
          startUpdateStatus(
            allList.toList(),
            force: _forceNextStatusRefresh,
          ),
        );
      }
      _forceNextStatusRefresh = false;
      needUpdate = true;
      if (allList.isEmpty) {
        updating.value = false;
      }
    }

    final displayList = _lastPublishedDisplay.isNotEmpty
        ? _lastPublishedDisplay
        : _buildDisplaySource();
    paginationEnabled.value = displayList.length > paginationThreshold;
    if (!paginationEnabled.value) {
      currentDisplayPage.value = 1;
      totalDisplayPages.value = 1;
      return displayList;
    }

    final effectivePageSize = _effectivePageSizeFor(displayList.length);
    final pageCount = _pageCountFor(displayList.length);
    final safePage = currentDisplayPage.value.clamp(1, pageCount);
    currentDisplayPage.value = safePage;
    totalDisplayPages.value = pageCount;

    final start = (safePage - 1) * effectivePageSize;
    if (start >= displayList.length) {
      return [];
    }
    final end =
        (start + effectivePageSize).clamp(0, displayList.length).toInt();
    return displayList.sublist(start, end);
  }

  /// 重建展示列表。刷新进行中只刷新在播集合（懒人模式切台依赖它），
  /// 不改动网格顺序，避免条目位移抢走遥控器焦点。
  void sortList({bool sortAll = true}) {
    final refreshing = updating.value;
    if (!refreshing && sortAll) {
      allList.assignAll(_sortFollowUsers(allList));
    }
    final displayList = _buildDisplaySource();
    _lastPublishedDisplay = displayList;
    paginationEnabled.value = displayList.length > paginationThreshold;
    late final List<FollowUser> pageItems;
    if (!paginationEnabled.value) {
      currentDisplayPage.value = 1;
      totalDisplayPages.value = 1;
      pageItems = displayList;
      list.assignAll(displayList);
    } else {
      final pageCount = _pageCountFor(displayList.length);
      totalDisplayPages.value = pageCount;
      if (currentDisplayPage.value > pageCount) {
        currentDisplayPage.value = pageCount;
      }
      if (currentDisplayPage.value < 1) {
        currentDisplayPage.value = 1;
      }
      final pageSize = _effectivePageSizeFor(displayList.length);
      final start = (currentDisplayPage.value - 1) * pageSize;
      final end = (start + pageSize).clamp(0, displayList.length).toInt();
      pageItems = displayList.sublist(start, end);
      list.assignAll(pageItems);
    }
    currentPage = currentDisplayPage.value;
    canLoadMore.value = false;
    updateLivingList();
    // 首页网格与关注页分页解耦：固定取展示列表头部，翻页不改变首页内容
    homeList.assignAll(buildHomeList(displayList, limit: homeListLimit));
    dataRevision.value++;
  }

  /// 统一的视图发布入口。
  /// 刷新进行中不发布：条目位置保持稳定，卡片状态由各自 Obx 更新，
  /// 否则每次重排都会打断焦点、并让懒人模式读到中间态顺序。
  /// 刷新结束、标签/搜索变化、本地重载时用 force: true 立即发布。
  void publishView({bool force = false, bool sortAll = true}) {
    if (!shouldPublishView(force: force, updating: updating.value)) {
      return;
    }
    final now = DateTime.now();
    if (!shouldPublishNow(
      now: now,
      last: _lastPublishAt,
      interval: publishInterval,
      force: force,
    )) {
      return;
    }
    _lastPublishAt = now;
    if (sortAll) {
      allList.assignAll(_sortFollowUsers(allList));
    }
    sortList(sortAll: false);
    Log.i(
      "关注视图发布 rev=${dataRevision.value} all=${allList.length} "
      "list=${list.length} home=${homeList.length} "
      "living=${livingList.length} force=$force",
    );
  }

  int _effectivePageSizeFor(int total) {
    if (total <= paginationThreshold) {
      return total <= 0 ? pageSize : total;
    }
    final maxPageSize = ((total / 2).floor() + 1).clamp(2, total).toInt();
    final effective = AppSettingsController.instance.followPageSize.value
        .clamp(2, maxPageSize)
        .toInt();
    if (effective != AppSettingsController.instance.followPageSize.value) {
      AppSettingsController.instance.setFollowPageSize(effective);
    }
    pageSize = effective;
    return effective;
  }

  int _pageCountFor(int total) {
    if (total <= paginationThreshold) {
      return 1;
    }
    return (total / _effectivePageSizeFor(total)).ceil().clamp(1, total);
  }

  void applyPageSizeSetting() {
    currentDisplayPage.value = 1;
    sortList();
  }

  List<FollowUser> get currentPageTargets => list.toList();

  String get currentRefreshScopeKey =>
      "page:${selectedTagName.value}:${currentDisplayPage.value}";

  List<String> get tagOptions {
    final tags = followTagList.map((item) => item.tag.trim()).toSet().toList()
      ..sort();
    return [allTagName, ...tags];
  }

  String get refreshTagLabel => selectedTagName.value == allTagName
      ? "刷新全部"
      : "刷新 ${selectedTagName.value}";

  Future<void> refreshCurrentPageStatus() async {
    await startUpdateStatus(
      paginationEnabled.value ? currentPageTargets : _buildDisplaySource(),
      force: true,
      scope: FollowRefreshScope.page(scopeKey: currentRefreshScopeKey),
    );
  }

  Future<void> refreshAllStatus() async {
    final tagName = selectedTagName.value;
    await startUpdateStatus(
      _buildRefreshTargets(_buildSelectedTagList()),
      force: true,
      scope: tagName == allTagName
          ? const FollowRefreshScope.all()
          : FollowRefreshScope.tag(
              tagId: tagName,
              tagName: tagName,
            ),
    );
  }

  Set<String>? _selectedTagMemberIds() {
    final tagName = selectedTagName.value;
    if (tagName == allTagName) {
      return null;
    }
    final tag = followTagList.firstWhereOrNull((e) => e.tag == tagName);
    return tag?.userId.toSet() ?? <String>{};
  }

  List<FollowUser> _buildDisplaySource() {
    final filtered = buildFollowDisplayList(
      allList,
      tagName: selectedTagName.value,
      tagMemberIds: _selectedTagMemberIds(),
      onlyLive: AppSettingsController.instance.followOnlyLive.value,
      keyword: searchKeyword.value,
      sort: false,
    );
    return follow_sort.sortFollowUsers(
      filtered,
      type: sortType.value,
      descending: sortDescending.value,
      siteName: (siteId) => Sites.allSites[siteId]?.name ?? siteId,
      lastWatchedAt: (id) => _lastWatchedMap[id],
    );
  }

  List<FollowUser> _buildSelectedTagList() {
    final tagName = selectedTagName.value;
    final memberIds = _selectedTagMemberIds();
    if (tagName == allTagName || memberIds == null) {
      return _sortFollowUsers(_distinctFollowUsers(allList));
    }
    return _sortFollowUsers(
      _distinctFollowUsers(
        allList.where((item) => memberIds.contains(item.id)),
      ),
    );
  }

  void setSelectedTagName(String tagName) {
    selectedTagName.value = tagOptions.contains(tagName) ? tagName : allTagName;
    currentDisplayPage.value = 1;
    sortList();
  }

  void _validateSelectedTag() {
    if (!tagOptions.contains(selectedTagName.value)) {
      selectedTagName.value = allTagName;
    }
  }

  void setSortType(follow_sort.FollowSortType type) {
    sortType.value = type;
    if (sortDescending.value != type.defaultDescending) {
      sortDescending.value = type.defaultDescending;
    }
    LocalStorageService.instance.setValue(
      LocalStorageService.kFollowSortType,
      type.name,
    );
    LocalStorageService.instance.setValue(
      LocalStorageService.kFollowSortDescending,
      sortDescending.value,
    );
    currentDisplayPage.value = 1;
    sortList();
  }

  void toggleSortDirection() {
    sortDescending.value = !sortDescending.value;
    LocalStorageService.instance.setValue(
      LocalStorageService.kFollowSortDescending,
      sortDescending.value,
    );
    currentDisplayPage.value = 1;
    sortList();
  }

  void enterBatchMode([String? followId]) {
    batchMode.value = true;
    if (followId != null) {
      toggleSelected(followId);
    }
  }

  void exitBatchMode() {
    batchMode.value = false;
    selectedFollowIds.clear();
  }

  void toggleSelected(String followId) {
    if (!selectedFollowIds.remove(followId)) {
      selectedFollowIds.add(followId);
    }
  }

  void selectAllDisplayed() {
    selectedFollowIds
      ..clear()
      ..addAll(_buildDisplaySource().map((item) => item.id));
  }

  void invertSelectionDisplayed() {
    for (final item in _buildDisplaySource()) {
      toggleSelected(item.id);
    }
  }

  /// 添加自定义标签，失败时 toast 并返回 false
  Future<bool> addTag(String name) async {
    final tagName = name.trim();
    if (tagName.isEmpty) {
      SmartDialog.showToast("标签名不能为空");
      return false;
    }
    if (tagName == allTagName) {
      SmartDialog.showToast("不能使用保留名称“$allTagName”");
      return false;
    }
    if (tagName.length > DBService.followTagMaxLength) {
      SmartDialog.showToast("标签名长度不能超过${DBService.followTagMaxLength}个字符");
      return false;
    }
    if (DBService.instance.getFollowTagExistByTag(tagName)) {
      SmartDialog.showToast("标签名重复，添加失败");
      return false;
    }
    final tag = await DBService.instance.addFollowTag(tagName);
    if (tag == null) {
      return false;
    }
    followTagList.add(tag);
    return true;
  }

  /// 重命名标签：同步更新实体、实体成员关系与所有 FollowUser.tag 冗余字符串
  Future<bool> renameTag(FollowUserTag tag, String newName) async {
    final tagName = newName.trim();
    if (tagName == tag.tag) {
      return true;
    }
    if (tagName.isEmpty) {
      SmartDialog.showToast("标签名不能为空，修改失败");
      return false;
    }
    if (tagName == allTagName) {
      SmartDialog.showToast("不能使用保留名称“$allTagName”");
      return false;
    }
    if (tagName.length > DBService.followTagMaxLength) {
      SmartDialog.showToast("标签名长度不能超过${DBService.followTagMaxLength}个字符，修改失败");
      return false;
    }
    if (DBService.instance.getFollowTagExistByTag(tagName)) {
      SmartDialog.showToast("标签名重复，修改失败");
      return false;
    }
    final oldName = tag.tag;
    final memberIds = tag.userId.toSet();
    for (final item in allList) {
      if (item.tag.trim() == oldName && memberIds.add(item.id)) {
        tag.userId.add(item.id);
      }
    }
    tag.tag = tagName;
    await DBService.instance.updateFollowTag(tag);

    final members = tag.userId
        .map(DBService.instance.followBox.get)
        .whereType<FollowUser>()
        .toList();
    FollowTagMembership.syncPrimaryTagNames(members, followTagList);
    await DBService.instance.addFollows(members);

    final index = followTagList.indexWhere((e) => e.id == tag.id);
    if (index >= 0) {
      followTagList[index] = tag;
    }
    if (selectedTagName.value == oldName) {
      selectedTagName.value = tagName;
    }
    return true;
  }

  /// 删除标签：仅移除该标签关系，主播仍可保留其他标签。
  Future<bool> deleteTag(FollowUserTag tag) async {
    final memberIds = List<String>.from(tag.userId);
    await DBService.instance.deleteFollowTag(tag.id);
    followTagList.removeWhere((item) => item.id == tag.id);

    final members = memberIds
        .map(DBService.instance.followBox.get)
        .whereType<FollowUser>()
        .toList();
    FollowTagMembership.syncPrimaryTagNames(members, followTagList);
    await DBService.instance.addFollows(members);

    if (selectedTagName.value == tag.tag) {
      selectedTagName.value = allTagName;
    }
    EventBus.instance.emit(Constant.kUpdateFollow, null);
    return true;
  }

  /// 直播间快捷设置标签：选择真实标签时增量加入，选择“全部”时清空标签关系。
  Future<bool> setItemTag(FollowUser item, String targetTagName) async {
    if (targetTagName == allTagName) {
      await setFollowTagIds([item.id], <String>{});
      return true;
    }

    final targetTag = followTagList.firstWhereOrNull(
      (e) => e.tag.trim() == targetTagName,
    );
    if (targetTag == null) {
      SmartDialog.showToast("标签不存在：$targetTagName");
      return false;
    }
    await addFollowsToTag([item.id], targetTag.id);
    return true;
  }

  /// 把一批关注增量加入目标标签，不影响它们已有的其他标签。
  /// 返回实际新增成员数。
  Future<int> moveFollowsToTag(
    List<String> followIds,
    FollowUserTag targetTag,
  ) async {
    final before = targetTag.userId.length;
    final changed = await addFollowsToTag(followIds, targetTag.id);
    if (!changed) {
      return 0;
    }
    final latest = followTagList.firstWhereOrNull((e) => e.id == targetTag.id);
    return latest == null ? 0 : latest.userId.length - before;
  }

  /// 用 [tagIds] 整体替换所选关注的标签集合，用于批量标签编辑。
  Future<void> setFollowTagIds(
    Iterable<String> followIds,
    Set<String> tagIds,
  ) async {
    final ids = followIds.toSet();
    if (ids.isEmpty) {
      return;
    }
    final changedTagIds = FollowTagMembership.replaceTagIds(
      tags: followTagList,
      followIds: ids,
      targetTagIds: tagIds,
    );
    await _persistTagChanges(changedTagIds);

    final follows = ids
        .map(DBService.instance.followBox.get)
        .whereType<FollowUser>()
        .toList();
    FollowTagMembership.syncPrimaryTagNames(follows, followTagList);
    await DBService.instance.addFollows(follows);
    _afterFollowRelationsChanged();
  }

  /// 增量加入标签，不覆盖其他标签。
  Future<bool> addFollowsToTag(
    Iterable<String> followIds,
    String tagId,
  ) async {
    final tag = followTagList.firstWhereOrNull((e) => e.id == tagId);
    if (tag == null) {
      return false;
    }
    final changed = FollowTagMembership.addToTag(
      tag: tag,
      followIds: followIds,
    );
    if (!changed) {
      return false;
    }
    await DBService.instance.updateFollowTag(tag);
    final follows = followIds
        .map(DBService.instance.followBox.get)
        .whereType<FollowUser>()
        .toList();
    FollowTagMembership.syncPrimaryTagNames(follows, followTagList);
    await DBService.instance.addFollows(follows);
    _refreshTagRx(tag);
    _afterFollowRelationsChanged();
    return true;
  }

  /// 从单个标签移除，不影响其他标签。
  Future<void> removeFollowsFromTag(
    Iterable<String> followIds,
    String tagId,
  ) async {
    final tag = followTagList.firstWhereOrNull((e) => e.id == tagId);
    if (tag == null) {
      return;
    }
    final changed = FollowTagMembership.removeFromTag(
      tag: tag,
      followIds: followIds,
    );
    if (!changed) {
      return;
    }
    await DBService.instance.updateFollowTag(tag);
    final follows = followIds
        .map(DBService.instance.followBox.get)
        .whereType<FollowUser>()
        .toList();
    FollowTagMembership.syncPrimaryTagNames(follows, followTagList);
    await DBService.instance.addFollows(follows);
    _refreshTagRx(tag);
    _afterFollowRelationsChanged();
  }

  Future<void> setSpecialFollowForIds(
    Iterable<String> followIds,
    bool special,
  ) async {
    final follows = followIds
        .map(DBService.instance.followBox.get)
        .whereType<FollowUser>()
        .toList();
    for (final item in follows) {
      item.isSpecialFollow = special;
    }
    await DBService.instance.addFollows(follows);
    _afterFollowRelationsChanged();
  }

  Future<void> deleteFollowsByIds(Iterable<String> followIds) async {
    final ids = followIds.toSet();
    if (ids.isEmpty) {
      return;
    }
    final changedTagIds = <String>{};
    for (final tag in followTagList) {
      final before = tag.userId.length;
      tag.userId.removeWhere(ids.contains);
      if (before != tag.userId.length) {
        changedTagIds.add(tag.id);
      }
    }
    await _persistTagChanges(changedTagIds);
    await DBService.instance.deleteFollows(ids);
    selectedFollowIds.removeAll(ids);
    _afterFollowRelationsChanged();
  }

  Future<void> _persistTagChanges(Set<String> tagIds) async {
    final tags = followTagList.where((tag) => tagIds.contains(tag.id)).toList();
    if (tags.isNotEmpty) {
      await DBService.instance.updateFollowTags(tags);
    }
    for (final tag in tags) {
      _refreshTagRx(tag);
    }
  }

  void _refreshTagRx(FollowUserTag tag) {
    final index = followTagList.indexWhere((e) => e.id == tag.id);
    if (index >= 0) {
      followTagList[index] = tag;
    }
  }

  void _afterFollowRelationsChanged() {
    loadLocalList();
    EventBus.instance.emit(Constant.kUpdateFollow, null);
  }

  void setSearchKeyword(String value) {
    searchKeyword.value = value.trim();
    currentDisplayPage.value = 1;
    sortList();
  }

  void clearSearchKeyword() {
    if (searchKeyword.value.isEmpty) {
      return;
    }
    searchKeyword.value = "";
    currentDisplayPage.value = 1;
    sortList();
  }

  void setDisplayStyle(String value) {
    AppSettingsController.instance.setFollowDisplayStyle(value);
    sortList();
  }

  void setOnlyLive(bool value) {
    AppSettingsController.instance.setFollowOnlyLive(value);
    currentDisplayPage.value = 1;
    sortList();
  }

  void setRefreshOnEnter(bool value) {
    AppSettingsController.instance.setFollowRefreshOnEnter(value);
  }

  void setShowLiveCover(bool value) {
    AppSettingsController.instance.setFollowShowLiveCover(value);
    sortList();
  }

  List<FollowUser> _buildRefreshTargets(Iterable<FollowUser> normalTargets) {
    final boundedTargets = _distinctFollowUsers(normalTargets);
    final specials =
        boundedTargets.where((item) => item.isSpecialFollow).toList();
    final normals =
        boundedTargets.where((item) => !item.isSpecialFollow).toList();
    return _distinctFollowUsers([
      ..._sortFollowUsers(specials),
      ..._sortFollowUsers(normals),
    ]);
  }

  _RefreshTargetPolicyResult _applyDouyinRefreshPolicy(
    List<FollowUser> orderedTargets, {
    required FollowRefreshScope scope,
    required bool hasFullDouyinCookie,
  }) {
    return _RefreshTargetPolicyResult(
      allowedTargets: orderedTargets,
      deferredTargets: const [],
      toastMessage:
          hasFullDouyinCookie ? "" : "抖音未登录时将自动降速刷新；若出现 444，会暂停并保留剩余任务供后续继续。",
    );
  }

  List<FollowUser> _distinctFollowUsers(Iterable<FollowUser> items) {
    return distinctFollowUsers(items);
  }

  String _refreshTargetKey(FollowUser item) {
    final uniqueId = item.id.trim().isNotEmpty
        ? item.id.trim()
        : "${item.siteId}_${item.roomId}";
    return "${item.siteId}|${item.roomId}|$uniqueId";
  }

  bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  _PersistedFollowRefreshTaskState? _loadPersistedRefreshTask(String scopeKey) {
    try {
      final rawState = LocalStorageService.instance.getValue(
        _refreshTaskStateStorageKey,
        "",
      );
      final rawTargets = LocalStorageService.instance.getValue(
        _refreshTaskTargetsStorageKey,
        "",
      );
      if (rawState.isEmpty || rawTargets.isEmpty) {
        return null;
      }
      final stateMap = jsonDecode(rawState);
      final targetsMap = jsonDecode(rawTargets);
      if (stateMap is! Map || targetsMap is! Map) {
        return null;
      }
      final state = _PersistedFollowRefreshTaskState.fromMaps(
        stateMap.cast<String, dynamic>(),
        targetsMap.cast<String, dynamic>(),
      );
      if (state.scopeKey != scopeKey) {
        return null;
      }
      return state;
    } catch (e) {
      Log.w("读取关注刷新续跑状态失败: $e");
      return null;
    }
  }

  Future<void> _persistRefreshTask({
    required FollowRefreshScope scope,
    required int total,
    required List<String> orderedKeys,
    required List<String> pendingKeys,
    required int successCount,
    required int failedCount,
    required int deferredCount,
  }) async {
    if (!scope.includeAllNormals) {
      return;
    }
    final statePayload = {
      "scopeKey": scope.scopeKey,
      "total": total,
      "successCount": successCount,
      "failedCount": failedCount,
      "deferredCount": deferredCount,
      "updatedAt": DateTime.now().toIso8601String(),
    };
    final targetPayload = {
      "orderedKeys": orderedKeys,
      "pendingKeys": pendingKeys,
    };
    await LocalStorageService.instance.setValue(
      _refreshTaskStateStorageKey,
      jsonEncode(statePayload),
    );
    await LocalStorageService.instance.setValue(
      _refreshTaskTargetsStorageKey,
      jsonEncode(targetPayload),
    );
    // Fix TV多开灰屏: 频繁写入导致localstorage膨胀，compact防止文件过大
    try {
      await LocalStorageService.instance.settingsBox.compact();
    } catch (e) {
      // compact失败不影响刷新，静默忽略
    }
  }

  Future<void> _clearPersistedRefreshTask() async {
    await LocalStorageService.instance.removeValue(_refreshTaskStateStorageKey);
    await LocalStorageService.instance
        .removeValue(_refreshTaskTargetsStorageKey);
  }

  void goToNextPage() {
    if (!paginationEnabled.value ||
        currentDisplayPage.value >= totalDisplayPages.value) {
      return;
    }
    currentDisplayPage.value += 1;
    sortList();
  }

  void goToPreviousPage() {
    if (!paginationEnabled.value || currentDisplayPage.value <= 1) {
      return;
    }
    currentDisplayPage.value -= 1;
    sortList();
  }

  List<FollowUser> _sortFollowUsers(Iterable<FollowUser> items) {
    return items.toList()..sort(compareFollowUsers);
  }

  int compareFollowUsers(FollowUser a, FollowUser b) {
    return compareFollowUsersValue(a, b);
  }

  void updateLivingList() {
    livingList.assignAll(
      _sortFollowUsers(allList.where((x) => x.liveStatus.value == 2)),
    );
  }

  int _getConcurrency(
    int total,
  ) {
    if (total <= 0) {
      return 1;
    }
    final manual =
        AppSettingsController.instance.effectiveUpdateFollowThreadCount;
    var concurrency = 8;
    if (manual > 0) {
      concurrency = manual.clamp(1, total).toInt();
    } else if (total <= 50) {
      concurrency = total < 2 ? total : 2;
    } else if (total <= 200) {
      concurrency = 3;
    } else {
      concurrency = 4;
    }
    return concurrency.clamp(1, total).toInt();
  }

  List<FollowUser> _buildManualDetailTargets(List<FollowUser> items) {
    final candidates = _distinctFollowUsers(
      items.where(
        (item) => item.siteId == Constant.kDouyin || item.liveStatus.value == 2,
      ),
    ).toList();
    return _deprioritizeCurrentRoom(_interleaveByPlatform(candidates));
  }

  String _detailRefreshStageLabel() => "正在补齐封面与标题";

  String _metadataFailureLabel(bool reconcileDouyinIdentity) {
    return reconcileDouyinIdentity ? "TV 关注详情补齐失败" : "TV 关注封面补齐失败";
  }

  String _metadataPhaseLogLabel(bool reconcileDouyinIdentity) {
    return reconcileDouyinIdentity ? "关注详情补齐阶段" : "关注封面补齐阶段";
  }

  String _metadataPhaseSummaryLabel(bool reconcileDouyinIdentity) {
    return reconcileDouyinIdentity ? "关注详情补齐" : "关注封面补齐";
  }

  String _metadataPhaseDetail(bool reconcileDouyinIdentity, int count) {
    final label = _metadataPhaseSummaryLabel(reconcileDouyinIdentity);
    return "$label完成 $count";
  }

  String _metadataPhaseDoneDetail(
    bool reconcileDouyinIdentity,
    int successCount,
    int failedCount,
  ) {
    final label = _metadataPhaseSummaryLabel(reconcileDouyinIdentity);
    if (failedCount <= 0) {
      return "$label完成 $successCount";
    }
    return "$label完成 $successCount  失败 $failedCount";
  }

  String _metadataPhaseLog(bool reconcileDouyinIdentity, int count) {
    final label = _metadataPhaseLogLabel(reconcileDouyinIdentity);
    return "$label开始，总数: $count";
  }

  String _metadataPhaseLogDone(
    bool reconcileDouyinIdentity,
    int successCount,
    int failedCount,
  ) {
    final label = _metadataPhaseLogLabel(reconcileDouyinIdentity);
    return "$label完成，成功: $successCount，失败: $failedCount";
  }

  String _metadataScopeStage(bool reconcileDouyinIdentity) {
    return reconcileDouyinIdentity ? _detailRefreshStageLabel() : "正在补齐预览";
  }

  int _capConcurrencyForCurrentContext(int value) {
    if (CurrentRoomService.instance.siteId.value == Constant.kDouyin) {
      return value.clamp(1, 4).toInt();
    }
    return value;
  }

  int _previewMetadataWorkerCount(List<FollowUser> orderedTargets) {
    final hasOthers = orderedTargets.any(
      (item) => item.siteId != Constant.kDouyin,
    );
    if (!hasOthers) {
      return 1;
    }
    return _capConcurrencyForCurrentContext(2);
  }

  int _detailMetadataWorkerCount(List<FollowUser> orderedTargets) {
    final hasOthers = orderedTargets.any(
      (item) => item.siteId != Constant.kDouyin,
    );
    if (!hasOthers) {
      return 1;
    }
    return _capConcurrencyForCurrentContext(2);
  }

  String _metadataStageProgressDetail(
    bool reconcileDouyinIdentity,
    int successCount,
    int failedCount,
  ) {
    if (failedCount <= 0) {
      return _metadataPhaseDetail(reconcileDouyinIdentity, successCount);
    }
    return _metadataPhaseDoneDetail(
      reconcileDouyinIdentity,
      successCount,
      failedCount,
    );
  }

  bool _shouldRefreshMetadataProgress(String? progressScopeKey) {
    return progressScopeKey != null && progressScopeKey.isNotEmpty;
  }

  int _normalizedMetadataCurrent(int current, int total) {
    return current.clamp(0, total).toInt();
  }

  int _normalizedMetadataTotal(int total) {
    return total < 0 ? 0 : total;
  }

  int _normalizedMetadataFailed(int failedCount) {
    return failedCount < 0 ? 0 : failedCount;
  }

  int _normalizedMetadataSuccess(int successCount) {
    return successCount < 0 ? 0 : successCount;
  }

  int _normalizedMetadataSkipped(int skippedCount) {
    return skippedCount < 0 ? 0 : skippedCount;
  }

  void _setMetadataRefreshProgress({
    required bool reconcileDouyinIdentity,
    required bool automatic,
    required String? progressScopeKey,
    required int current,
    required int total,
    required int successCount,
    required int failedCount,
    bool completed = false,
  }) {
    if (!_shouldRefreshMetadataProgress(progressScopeKey)) {
      return;
    }
    final normalizedTotal = _normalizedMetadataTotal(total);
    _setRefreshProgress(
      active: !completed,
      automatic: automatic,
      scopeKey: progressScopeKey!,
      stage: _metadataScopeStage(reconcileDouyinIdentity),
      current: _normalizedMetadataCurrent(current, normalizedTotal),
      total: normalizedTotal,
      successCount: _normalizedMetadataSuccess(successCount),
      failedCount: _normalizedMetadataFailed(failedCount),
      skippedCount: _normalizedMetadataSkipped(0),
      completed: completed,
      detail: _metadataStageProgressDetail(
        reconcileDouyinIdentity,
        successCount,
        failedCount,
      ),
    );
  }

  int _metadataWorkerCount(
    List<FollowUser> orderedTargets, {
    required bool reconcileDouyinIdentity,
  }) {
    final manual =
        AppSettingsController.instance.effectiveUpdateFollowThreadCount;
    if (manual > 0) {
      return _capConcurrencyForCurrentContext(
        manual.clamp(1, orderedTargets.length).toInt(),
      );
    }
    return reconcileDouyinIdentity
        ? _detailMetadataWorkerCount(orderedTargets)
        : _previewMetadataWorkerCount(orderedTargets);
  }

  String _getConcurrencyMode() {
    final manual =
        AppSettingsController.instance.effectiveUpdateFollowThreadCount;
    return manual > 0 ? "手动($manual)" : "自动";
  }

  List<FollowUser> _interleaveByPlatform(List<FollowUser> items) {
    final grouped = <String, Queue<FollowUser>>{};
    for (final item in items) {
      grouped.putIfAbsent(item.siteId, () => Queue<FollowUser>()).add(item);
    }

    final result = <FollowUser>[];
    while (grouped.values.any((queue) => queue.isNotEmpty)) {
      for (final queue in grouped.values) {
        if (queue.isNotEmpty) {
          result.add(queue.removeFirst());
        }
      }
    }
    return result;
  }

  List<FollowUser> _deprioritizeCurrentRoom(List<FollowUser> items) {
    final currentKey = CurrentRoomService.instance.currentKey;
    if (currentKey.isEmpty) {
      return items;
    }
    final currentItems = <FollowUser>[];
    final others = <FollowUser>[];
    for (final item in items) {
      final itemKey = "${item.siteId}_${item.roomId}";
      if (itemKey == currentKey) {
        currentItems.add(item);
      } else {
        others.add(item);
      }
    }
    return [...others, ...currentItems];
  }

  Future<void> startUpdateStatus(
    List<FollowUser> followList, {
    bool force = false,
    FollowRefreshScope? scope,
  }) async {
    final resolvedScope = scope ?? FollowRefreshScope.all(automatic: !force);
    final now = DateTime.now();
    final lastStartedAt = _lastUpdateStatusStartedAt;
    if (!force &&
        lastStartedAt != null &&
        now.difference(lastStartedAt) < updateStatusCooldown) {
      Log.i("关注状态刷新过于频繁，已跳过本次网络刷新");
      updating.value = false;
      _resetRefreshProgress();
      sortList();
      return;
    }

    if (updating.value &&
        refreshProgress.value.active &&
        refreshProgress.value.scopeKey == resolvedScope.scopeKey &&
        !refreshProgress.value.completed) {
      Log.i("同一刷新任务仍在进行，复用当前进度: ${resolvedScope.scopeKey}");
      return;
    }

    _lastUpdateStatusStartedAt = now;
    final generation = ++_updateGeneration;
    final automatic = resolvedScope.automatic;
    _cancelRefreshProgressReset();
    if (updating.value) {
      Log.i("已有关注状态刷新任务，旧任务会被新任务替换");
    }
    updating.value = true;
    _setRefreshProgress(
      active: true,
      automatic: automatic,
      scopeKey: resolvedScope.scopeKey,
      stage: resolvedScope.stage,
      current: 0,
      total: followList.length,
    );

    try {
      if (followList.isEmpty) {
        sortList();
        return;
      }

      final concurrency = _getConcurrency(
        followList.length,
      );
      final hasFullDouyinCookie = DouyinCookieHelper.hasFullCookie(
        (Sites.allSites[Constant.kDouyin]?.liveSite as DouyinSite?)?.cookie ??
            "",
      );
      Log.i(
        "开始更新关注状态，并发数: $concurrency，模式: ${_getConcurrencyMode()}，总数: ${followList.length}，"
        "scope=${resolvedScope.scopeKey} fullDouyinCookie=$hasFullDouyinCookie",
      );

      final orderedTargets = _deprioritizeCurrentRoom(
        _interleaveByPlatform(followList),
      );
      final isHugeTask = followList.length >= hugeRefreshTaskThreshold;
      final filteredTargets = _applyDouyinRefreshPolicy(
        orderedTargets,
        scope: resolvedScope,
        hasFullDouyinCookie: hasFullDouyinCookie,
      );
      final allowedTargets = filteredTargets.allowedTargets;
      final orderedAllowedKeys = allowedTargets.map(_refreshTargetKey).toList();
      final targetByKey = <String, FollowUser>{
        for (final item in allowedTargets) _refreshTargetKey(item): item,
      };
      final persistedTask = _loadPersistedRefreshTask(resolvedScope.scopeKey);
      final resumeTask = resolvedScope.includeAllNormals &&
          persistedTask != null &&
          _sameStringList(persistedTask.orderedKeys, orderedAllowedKeys) &&
          persistedTask.pendingKeys.isNotEmpty;
      final pendingKeys = resumeTask
          ? persistedTask.pendingKeys
              .where(targetByKey.containsKey)
              .toList(growable: true)
          : orderedAllowedKeys.toList(growable: true);
      final taskQueue = Queue<FollowUser>.from(
        pendingKeys.map((key) => targetByKey[key]).whereType<FollowUser>(),
      );
      final douyinTargetCount = filteredTargets.allowedTargets
          .where((item) => item.siteId == Constant.kDouyin)
          .length;
      final douyinLimiter = douyinTargetCount > 0
          ? DouyinFollowRefreshLimiter.forTargetCount(douyinTargetCount)
          : null;
      final resumedSuccessCount = persistedTask?.successCount ?? 0;
      final resumedFailedCount = persistedTask?.failedCount ?? 0;
      var completed = resumeTask ? resumedSuccessCount + resumedFailedCount : 0;
      var successCount = resumeTask ? resumedSuccessCount : 0;
      var failedCount = resumeTask ? resumedFailedCount : 0;
      var deferredCount = filteredTargets.deferredTargets.length;
      var limitedCount = 0;
      var pausedForResume = false;

      if (resolvedScope.includeAllNormals) {
        unawaited(
          _persistRefreshTask(
            scope: resolvedScope,
            total: followList.length,
            orderedKeys: orderedAllowedKeys,
            pendingKeys: pendingKeys,
            successCount: successCount,
            failedCount: failedCount,
            deferredCount: deferredCount,
          ),
        );
      }

      if (filteredTargets.deferredTargets.isNotEmpty) {
        Log.w(
          "抖音全量刷新受限：scope=${resolvedScope.scopeKey} deferred=$deferredCount "
          "allowedDouyin=$douyinTargetCount requiresFullCookie=true",
        );
        if (filteredTargets.toastMessage.isNotEmpty) {
          SmartDialog.showToast(filteredTargets.toastMessage);
        }
      }
      if (resumeTask) {
        Log.i(
          "继续上次未完成的全量关注刷新：scope=${resolvedScope.scopeKey} remaining=$pendingKeys.length",
        );
      }

      void updateProgress({required bool active, required bool done}) {
        final detail = [
          "成功 $successCount",
          if (failedCount > 0) "失败 $failedCount",
          if (deferredCount > 0) "待续跑 $deferredCount",
        ].join("  ");
        _setRefreshProgress(
          active: active,
          automatic: automatic,
          scopeKey: resolvedScope.scopeKey,
          stage: resolvedScope.stage,
          current: completed,
          total: followList.length,
          successCount: successCount,
          failedCount: failedCount,
          deferredCount: deferredCount,
          detail: detail,
          completed: done,
        );
      }

      updateProgress(active: true, done: false);

      Future<void> worker(int workerIndex) async {
        while (taskQueue.isNotEmpty) {
          if (generation != _updateGeneration || pausedForResume) {
            return;
          }
          final item = taskQueue.removeFirst();
          final result = await _updateLiveStatus(
            item,
            generation: generation,
            douyinLimiter: douyinLimiter,
            workerIndex: workerIndex,
          );
          if (generation != _updateGeneration) {
            return;
          }
          if (result.limited) {
            limitedCount++;
          }
          final targetKey = _refreshTargetKey(item);
          if (!result.keepPending) {
            pendingKeys.remove(targetKey);
          }
          switch (result.outcome) {
            case _FollowRefreshItemOutcome.success:
              successCount++;
              completed++;
              break;
            case _FollowRefreshItemOutcome.failed:
              failedCount++;
              completed++;
              break;
            case _FollowRefreshItemOutcome.deferred:
            case _FollowRefreshItemOutcome.skipped:
              break;
          }
          if (result.pauseRemaining) {
            pausedForResume = true;
            deferredCount =
                filteredTargets.deferredTargets.length + pendingKeys.length;
          }
          if (resolvedScope.includeAllNormals &&
              shouldPersistNow(
                now: DateTime.now(),
                last: _lastPersistAt,
                interval: persistInterval,
                force: pausedForResume,
              )) {
            _lastPersistAt = DateTime.now();
            unawaited(
              _persistRefreshTask(
                scope: resolvedScope,
                total: followList.length,
                orderedKeys: orderedAllowedKeys,
                pendingKeys: pendingKeys,
                successCount: successCount,
                failedCount: failedCount,
                deferredCount: deferredCount,
              ),
            );
          }
          // 进度条对超大任务降频刷新，避免每完成一项就整页重建
          if (!isHugeTask || completed % 20 == 0 || pendingKeys.isEmpty) {
            updateProgress(active: true, done: false);
          }
          // 刷新期间不发布视图：条目位置保持稳定，卡片状态由各自 Obx 更新
        }
      }

      final workers = <Future<void>>[];
      for (var i = 0; i < concurrency; i++) {
        workers.add(worker(i));
      }
      await Future.wait(workers);

      if (generation != _updateGeneration) {
        return;
      }
      publishView(force: true);
      if (douyinLimiter != null) {
        final summary = douyinLimiter.finish(douyinTargetCount);
        Log.i(
          "抖音关注刷新总结 scope=${resolvedScope.scopeKey} target=${summary.targetCount} "
          "startConcurrency=${summary.initialConcurrency} "
          "startInterval=${summary.initialInterval.inMilliseconds}ms "
          "finalInterval=${summary.finalInterval.inMilliseconds}ms "
          "success=${summary.successCount} limited=${summary.limitedCount} "
          "cooldown=${summary.cooledDown} elapsed=${summary.elapsed.inMilliseconds}ms "
          "failed=$failedCount deferred=$deferredCount limitedObserved=$limitedCount",
        );
      }
      if (pendingKeys.isNotEmpty) {
        deferredCount =
            filteredTargets.deferredTargets.length + pendingKeys.length;
      }
      updateProgress(active: false, done: true);
      if (resolvedScope.includeAllNormals) {
        if (pendingKeys.isEmpty) {
          await _clearPersistedRefreshTask();
        } else {
          await _persistRefreshTask(
            scope: resolvedScope,
            total: followList.length,
            orderedKeys: orderedAllowedKeys,
            pendingKeys: pendingKeys,
            successCount: successCount,
            failedCount: failedCount,
            deferredCount: deferredCount,
          );
        }
      }
      if (!automatic && generation == _updateGeneration) {
        final detailTargets = _buildManualDetailTargets(followList);
        if (detailTargets.isNotEmpty) {
          Log.i(
            "${_metadataPhaseLog(true, detailTargets.length)}，scope=${resolvedScope.scopeKey}",
          );
          await _refreshMetadataTargets(
            detailTargets,
            reconcileDouyinIdentity: true,
            progressScopeKey: resolvedScope.scopeKey,
            automatic: automatic,
          );
          // 元数据阶段还会改直播状态/封面，必须再发布一次
          publishView(force: true);
        }
      }
    } finally {
      if (generation == _updateGeneration) {
        // 无论成功、被顶掉还是提前返回，都保证视图与内存状态一致
        publishView(force: true);
        updating.value = false;
        _finishRefreshProgressLifecycle(generation);
      }
    }
  }

  void _setRefreshProgress({
    required bool active,
    required bool automatic,
    required String scopeKey,
    required String stage,
    required int current,
    required int total,
    int successCount = 0,
    int failedCount = 0,
    int deferredCount = 0,
    int skippedCount = 0,
    bool completed = false,
    bool background = false,
    String detail = "",
  }) {
    refreshProgress.value = FollowRefreshProgress(
      active: active,
      automatic: automatic,
      scopeKey: scopeKey,
      stage: stage,
      current: current.clamp(0, total).toInt(),
      total: total,
      successCount: successCount,
      failedCount: failedCount,
      deferredCount: deferredCount,
      skippedCount: skippedCount,
      completed: completed,
      background: background,
      detail: detail,
    );
  }

  void _resetRefreshProgress() {
    _cancelRefreshProgressReset();
    refreshProgress.value = const FollowRefreshProgress.idle();
  }

  void _cancelRefreshProgressReset() {
    _refreshProgressResetTimer?.cancel();
    _refreshProgressResetTimer = null;
  }

  void _finishRefreshProgressLifecycle(int generation) {
    if (refreshProgress.value.completed) {
      _scheduleRefreshProgressReset(generation);
      return;
    }
    _resetRefreshProgress();
  }

  void _scheduleRefreshProgressReset(int generation) {
    _cancelRefreshProgressReset();
    _refreshProgressResetTimer = Timer(
      refreshProgressCompletionHold,
      () {
        if (generation != _updateGeneration) {
          return;
        }
        if (updating.value || !refreshProgress.value.completed) {
          return;
        }
        _resetRefreshProgress();
      },
    );
  }

  Future<_FollowRefreshItemResult> _updateLiveStatus(
    FollowUser item, {
    int? generation,
    DouyinFollowRefreshLimiter? douyinLimiter,
    int workerIndex = 0,
  }) async {
    try {
      if (item.siteId == Constant.kDouyin && douyinLimiter != null) {
        await douyinLimiter.beforeRequest(workerIndex);
      }
      final site = Sites.allSites[item.siteId]!;
      final isLiving = await site.liveSite.getLiveStatus(roomId: item.roomId);
      if (generation != null && generation != _updateGeneration) {
        return const _FollowRefreshItemResult(
            _FollowRefreshItemOutcome.deferred);
      }
      if (item.siteId == Constant.kDouyin && douyinLimiter != null) {
        douyinLimiter.onSuccess();
      }
      item.liveStatus.value = isLiving ? 2 : 1;
      await DBService.instance.addFollow(item);
      return const _FollowRefreshItemResult(_FollowRefreshItemOutcome.success);
    } catch (e) {
      if (generation != null && generation != _updateGeneration) {
        return const _FollowRefreshItemResult(
            _FollowRefreshItemOutcome.deferred);
      }
      var limited = false;
      if (_isDouyinLimited(item, e)) {
        limited = true;
        if (douyinLimiter != null) {
          douyinLimiter.onLimited();
          _handleDouyinLimited();
        } else {
          _handleDouyinLimited();
        }
      }
      Log.i("关注刷新单项失败: $e");
      if (limited) {
        return const _FollowRefreshItemResult(
          _FollowRefreshItemOutcome.deferred,
          limited: true,
          keepPending: true,
          pauseRemaining: true,
        );
      }
      return _FollowRefreshItemResult(
        _FollowRefreshItemOutcome.failed,
        limited: limited,
      );
    }
  }

  Future<void> _reconcileDouyinFollowIdentity(
    FollowUser item,
    dynamic liveSite, {
    required int? generation,
    LiveRoomDetail? detail,
  }) async {
    final resolvedDetail =
        detail ?? await liveSite.getRoomDetail(roomId: item.roomId);
    if (generation != null && generation != _updateGeneration) {
      return;
    }
    final resolvedRoomId = resolvedDetail.roomId.trim();
    if (resolvedRoomId.isNotEmpty && resolvedRoomId != item.roomId) {
      final oldId = item.id;
      final newId = "${item.siteId}_$resolvedRoomId";
      await DBService.instance.deleteFollow(oldId);
      item.id = newId;
      item.roomId = resolvedRoomId;
    }
    final title = resolvedDetail.title.trim();
    final cover = resolvedDetail.cover.trim();
    if (title.isNotEmpty) {
      item.roomTitle = title;
    }
    if (cover.isNotEmpty) {
      item.roomCover = cover;
    }
    if (title.isNotEmpty || cover.isNotEmpty) {
      item.previewUpdatedAt = DateTime.now();
    }
    item.liveStatus.value = resolvedDetail.status ? 2 : 1;
    await DBService.instance.addFollow(item);
  }

  List<FollowUser> _buildPreviewTargets(
    Iterable<FollowUser> items, {
    bool force = false,
  }) {
    final now = DateTime.now();
    return _sortFollowUsers(
      _distinctFollowUsers(
        items.where((item) {
          if (item.liveStatus.value != 2) {
            return false;
          }
          final targetKey = _refreshTargetKey(item);
          if (_previewRefreshingKeys.contains(targetKey)) {
            return false;
          }
          if (force) {
            return true;
          }
          final missingPreview =
              item.roomTitle.trim().isEmpty || item.roomCover.trim().isEmpty;
          if (missingPreview) {
            return true;
          }
          final updatedAt = item.previewUpdatedAt;
          if (updatedAt == null) {
            return true;
          }
          return now.difference(updatedAt) > const Duration(minutes: 30);
        }),
      ),
    );
  }

  Future<void> refreshVisiblePreviews(
    Iterable<FollowUser> items, {
    bool force = false,
  }) async {
    if (!AppSettingsController.instance.followShowLiveCover.value) {
      return;
    }
    final targets = _buildPreviewTargets(items, force: force);
    if (targets.isEmpty) {
      return;
    }
    final keys = targets.map(_refreshTargetKey).toList(growable: false);
    _previewRefreshingKeys.addAll(keys);
    try {
      await _refreshMetadataTargets(
        targets,
        reconcileDouyinIdentity: false,
      );
    } finally {
      _previewRefreshingKeys.removeAll(keys);
    }
  }

  Future<FollowUser> resolveFollowBeforeEnter(FollowUser item) async {
    if (item.siteId != Constant.kDouyin) {
      return item;
    }
    await _refreshMetadataTargets([item], reconcileDouyinIdentity: true);
    return item;
  }

  Future<void> _refreshMetadataTargets(
    List<FollowUser> targets, {
    required bool reconcileDouyinIdentity,
    String? progressScopeKey,
    bool automatic = false,
  }) async {
    final orderedTargets = _sortFollowUsers(_distinctFollowUsers(targets));
    if (orderedTargets.isEmpty) {
      return;
    }
    final generation = _updateGeneration;
    var changed = false;
    var completed = 0;
    var successCount = 0;
    var failedCount = 0;
    void updateMetadataProgress({required bool done}) {
      _setMetadataRefreshProgress(
        reconcileDouyinIdentity: reconcileDouyinIdentity,
        automatic: automatic,
        progressScopeKey: progressScopeKey,
        current: completed,
        total: orderedTargets.length,
        successCount: successCount,
        failedCount: failedCount,
        completed: done,
      );
    }

    updateMetadataProgress(done: false);

    Future<void> worker(Queue<FollowUser> queue) async {
      while (queue.isNotEmpty) {
        if (generation != _updateGeneration) {
          return;
        }
        final item = queue.removeFirst();
        try {
          final site = Sites.allSites[item.siteId]!;
          final detail = await site.liveSite.getRoomDetail(roomId: item.roomId);
          if (generation != _updateGeneration) {
            return;
          }
          if (reconcileDouyinIdentity && item.siteId == Constant.kDouyin) {
            await _reconcileDouyinFollowIdentity(
              item,
              site.liveSite,
              generation: generation,
              detail: detail,
            );
            changed = true;
            successCount++;
            completed++;
            updateMetadataProgress(done: false);
            continue;
          }
          final title = detail.title.trim();
          final cover = detail.cover.trim();
          if (title.isNotEmpty && title != item.roomTitle) {
            item.roomTitle = title;
            changed = true;
          }
          if (cover.isNotEmpty && cover != item.roomCover) {
            item.roomCover = cover;
            changed = true;
          }
          if (title.isNotEmpty || cover.isNotEmpty) {
            item.previewUpdatedAt = DateTime.now();
            changed = true;
          }
          await DBService.instance.addFollow(item);
          successCount++;
        } catch (e) {
          failedCount++;
          Log.i(
            "${_metadataFailureLabel(reconcileDouyinIdentity)}(${item.siteId}/${item.roomId}): $e",
          );
        }
        completed++;
        updateMetadataProgress(done: false);
      }
    }

    final douyinQueue = Queue<FollowUser>.from(
      orderedTargets.where((item) => item.siteId == Constant.kDouyin),
    );
    final otherQueue = Queue<FollowUser>.from(
      orderedTargets.where((item) => item.siteId != Constant.kDouyin),
    );
    final futures = <Future<void>>[];
    if (douyinQueue.isNotEmpty) {
      futures.add(worker(douyinQueue));
    }
    if (otherQueue.isNotEmpty) {
      final workerCount = _metadataWorkerCount(
        orderedTargets,
        reconcileDouyinIdentity: reconcileDouyinIdentity,
      );
      futures.addAll(List.generate(workerCount, (_) => worker(otherQueue)));
    }
    await Future.wait(futures);
    if (generation != _updateGeneration) {
      return;
    }
    updateMetadataProgress(done: true);
    Log.i(
      _metadataPhaseLogDone(
        reconcileDouyinIdentity,
        successCount,
        failedCount,
      ),
    );
    if (changed) {
      sortList();
    }
  }

  bool _isDouyinLimited(FollowUser item, Object error) {
    return item.siteId == Constant.kDouyin &&
        error is CoreError &&
        error.statusCode == 444;
  }

  void _handleDouyinLimited() {
    Log.w("抖音访问受限，已自动降速并继续刷新当前任务");
  }

  void removeItem(FollowUser item, {bool refresh = true}) async {
    final result = await Utils.showAlertDialog(
      "确定要取消关注 ${item.userName} 吗?",
      title: "取消关注",
    );
    if (!result) {
      return;
    }
    await DBService.instance.followBox.delete(item.id);
    if (refresh) {
      refreshData(forceStatus: false);
    } else {
      allList.remove(item);
      list.remove(item);
      livingList.remove(item);
    }
  }

  @override
  void onClose() {
    _updateGeneration++;
    updating.value = false;
    _cancelRefreshProgressReset();
    _resetRefreshProgress();
    updateTimer?.cancel();
    subscription?.cancel();
    super.onClose();
  }
}

enum _FollowRefreshItemOutcome {
  success,
  failed,
  deferred,
  skipped,
}

class _FollowRefreshItemResult {
  final _FollowRefreshItemOutcome outcome;
  final bool limited;
  final bool keepPending;
  final bool pauseRemaining;

  const _FollowRefreshItemResult(
    this.outcome, {
    this.limited = false,
    this.keepPending = false,
    this.pauseRemaining = false,
  });
}

class _RefreshTargetPolicyResult {
  final List<FollowUser> allowedTargets;
  final List<FollowUser> deferredTargets;
  final String toastMessage;

  const _RefreshTargetPolicyResult({
    required this.allowedTargets,
    required this.deferredTargets,
    this.toastMessage = "",
  });
}

class _PersistedFollowRefreshTaskState {
  final String scopeKey;
  final int total;
  final int successCount;
  final int failedCount;
  final int deferredCount;
  final List<String> orderedKeys;
  final List<String> pendingKeys;

  const _PersistedFollowRefreshTaskState({
    required this.scopeKey,
    required this.total,
    required this.successCount,
    required this.failedCount,
    required this.deferredCount,
    required this.orderedKeys,
    required this.pendingKeys,
  });

  factory _PersistedFollowRefreshTaskState.fromMaps(
    Map<String, dynamic> state,
    Map<String, dynamic> targets,
  ) {
    List<String> readList(dynamic value) {
      if (value is! List) {
        return const [];
      }
      return value.map((item) => item.toString()).toList();
    }

    return _PersistedFollowRefreshTaskState(
      scopeKey: state["scopeKey"]?.toString() ?? "",
      total: (state["total"] as num?)?.toInt() ?? 0,
      successCount: (state["successCount"] as num?)?.toInt() ?? 0,
      failedCount: (state["failedCount"] as num?)?.toInt() ?? 0,
      deferredCount: (state["deferredCount"] as num?)?.toInt() ?? 0,
      orderedKeys: readList(targets["orderedKeys"]),
      pendingKeys: readList(targets["pendingKeys"]),
    );
  }
}

class DouyinFollowRefreshLimiter {
  final int initialConcurrency;
  final Duration initialInterval;
  Duration _currentInterval;
  final Stopwatch _stopwatch = Stopwatch()..start();
  Future<void> _gate = Future.value();
  DateTime? _lastRequestAt;
  int _successCount = 0;
  int _limitedCount = 0;
  bool _cooledDown = false;

  DouyinFollowRefreshLimiter._({
    required this.initialConcurrency,
    required this.initialInterval,
  }) : _currentInterval = initialInterval;

  factory DouyinFollowRefreshLimiter.forTargetCount(int targetCount) {
    if (targetCount <= 20) {
      return DouyinFollowRefreshLimiter._(
        initialConcurrency: targetCount.clamp(1, 4).toInt(),
        initialInterval: const Duration(milliseconds: 220),
      );
    }
    if (targetCount <= 100) {
      return DouyinFollowRefreshLimiter._(
        initialConcurrency: 4,
        initialInterval: const Duration(milliseconds: 360),
      );
    }
    return DouyinFollowRefreshLimiter._(
      initialConcurrency: 4,
      initialInterval: const Duration(milliseconds: 520),
    );
  }

  Future<void> beforeRequest(int workerIndex) {
    final next = _gate.then((_) async {
      final lastRequestAt = _lastRequestAt;
      if (lastRequestAt != null) {
        final elapsed = DateTime.now().difference(lastRequestAt);
        if (elapsed < _currentInterval) {
          await Future.delayed(_currentInterval - elapsed);
        }
      }
      _lastRequestAt = DateTime.now();
    });
    _gate = next.catchError((_) {});
    return next;
  }

  void onSuccess() {
    _successCount++;
  }

  void onLimited() {
    _limitedCount++;
    _cooledDown = true;
    final nextMs = (_currentInterval.inMilliseconds * 1.8).round();
    _currentInterval = Duration(
      milliseconds: nextMs.clamp(600, 2600).toInt(),
    );
  }

  DouyinFollowRefreshSummary finish(int targetCount) {
    _stopwatch.stop();
    return DouyinFollowRefreshSummary(
      targetCount: targetCount,
      initialConcurrency: initialConcurrency,
      initialInterval: initialInterval,
      finalInterval: _currentInterval,
      successCount: _successCount,
      limitedCount: _limitedCount,
      cooledDown: _cooledDown,
      elapsed: _stopwatch.elapsed,
    );
  }
}

/// 发布节流判定（纯函数，便于单测）：force 立即发布，否则需间隔 [interval]。
bool shouldPublishNow({
  required DateTime now,
  required DateTime? last,
  required Duration interval,
  required bool force,
}) {
  if (force) {
    return true;
  }
  if (last == null) {
    return true;
  }
  return now.difference(last) >= interval;
}

/// 刷新任务落盘节流判定（纯函数，便于单测）。
/// 大关注量时每条状态都全量写盘会造成 IO 风暴，故按 [interval] 节流。
bool shouldPersistNow({
  required DateTime now,
  required DateTime? last,
  required Duration interval,
  required bool force,
}) {
  return shouldPublishNow(
    now: now,
    last: last,
    interval: interval,
    force: force,
  );
}

/// 是否允许发布视图（纯函数，便于单测）：
/// 刷新进行中且非强制时保持网格静止，避免焦点被打断。
bool shouldPublishView({required bool force, required bool updating}) {
  return force || !updating;
}

/// 首页网格数据（纯函数，便于单测）：取展示列表头部 [limit] 条，
/// 与关注页分页状态无关，翻页不会影响首页。
List<FollowUser> buildHomeList(List<FollowUser> displayList, {int limit = 60}) {
  if (limit <= 0) {
    return const [];
  }
  if (displayList.length <= limit) {
    return List<FollowUser>.of(displayList);
  }
  return displayList.sublist(0, limit);
}

/// 关注卡片排序：特别关注 > 直播中 > 关注时间倒序。
int compareFollowUsersValue(FollowUser a, FollowUser b) {
  if (a.isSpecialFollow != b.isSpecialFollow) {
    return a.isSpecialFollow ? -1 : 1;
  }
  final aLiving = a.liveStatus.value == 2;
  final bLiving = b.liveStatus.value == 2;
  if (aLiving != bLiving) {
    return aLiving ? -1 : 1;
  }
  return b.addTime.compareTo(a.addTime);
}

/// 按 siteId|roomId 去重（保留首次出现），与旧实现保持一致。
List<FollowUser> distinctFollowUsers(Iterable<FollowUser> items) {
  final result = <FollowUser>[];
  final seenIds = <String>{};
  for (final item in items) {
    final siteId = item.siteId.trim();
    final roomId = item.roomId.trim();
    final uniqueId =
        siteId.isEmpty || roomId.isEmpty ? item.id.trim() : "$siteId|$roomId";
    if (seenIds.add(uniqueId)) {
      result.add(item);
    }
  }
  return result;
}

/// 关注列表的展示顺序（纯函数，便于单测）：
/// 按标签过滤 → 只看直播 → 关键字 → 去重 → 排序。
List<FollowUser> buildFollowDisplayList(
  Iterable<FollowUser> all, {
  required String tagName,
  Set<String>? tagMemberIds,
  required bool onlyLive,
  required String keyword,
  bool sort = true,
  int Function(FollowUser, FollowUser)? comparator,
}) {
  Iterable<FollowUser> items = all;
  if (tagName != FollowUserService.allTagName) {
    final memberIds = tagMemberIds;
    items = memberIds == null
        ? items.where((item) => item.tag.trim() == tagName)
        : items.where((item) => memberIds.contains(item.id));
  }
  if (onlyLive) {
    items = items.where((item) => item.liveStatus.value == 2);
  }
  final trimmed = keyword.trim().toLowerCase();
  if (trimmed.isNotEmpty) {
    items = items.where(
      (item) => item.userName.toLowerCase().contains(trimmed),
    );
  }
  final result = distinctFollowUsers(items);
  if (sort) {
    result.sort(comparator ?? compareFollowUsersValue);
  }
  return result;
}

class DouyinFollowRefreshSummary {
  final int targetCount;
  final int initialConcurrency;
  final Duration initialInterval;
  final Duration finalInterval;
  final int successCount;
  final int limitedCount;
  final bool cooledDown;
  final Duration elapsed;

  const DouyinFollowRefreshSummary({
    required this.targetCount,
    required this.initialConcurrency,
    required this.initialInterval,
    required this.finalInterval,
    required this.successCount,
    required this.limitedCount,
    required this.cooledDown,
    required this.elapsed,
  });
}
