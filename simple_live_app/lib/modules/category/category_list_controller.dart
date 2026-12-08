import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils/error_message_formatter.dart';
import 'package:simple_live_app/services/offline_snapshot_cache.dart';
import 'package:simple_live_core/simple_live_core.dart';

class CategoryListController extends BasePageController<AppLiveCategory> {
  final Site site;
  CategoryListController(this.site);

  bool _closed = false;

  @override
  Future<void> loadData() async {
    if (loadding || _closed) return;
    final page = currentPage;
    loadding = true;
    pageError.value = false;
    pageEmpty.value = false;
    notLogin.value = false;
    final request = getData(page, pageSize);
    var requestSettled = false;
    if (page == 1 && list.isEmpty && OfflineSnapshotCache.instance.enabled) {
      unawaited(
        OfflineSnapshotCache.instance.loadCategories(site.id).then((cached) {
          if (!_closed &&
              !requestSettled &&
              list.isEmpty &&
              cached.isNotEmpty) {
            list.assignAll(cached.map(AppLiveCategory.fromLiveCategory));
            pageLoadding.value = false;
          }
        }),
      );
    }
    pageLoadding.value = page == 1 && list.isEmpty;
    try {
      final result = await request;
      requestSettled = true;
      if (_closed) return;
      if (page == 1) {
        list.assignAll(result);
        canLoadMore.value = false;
        pageEmpty.value = list.isEmpty;
      } else {
        canLoadMore.value = false;
      }
    } catch (e) {
      requestSettled = true;
      if (_closed) return;
      if (page == 1 &&
          list.isEmpty &&
          OfflineSnapshotCache.instance.enabled) {
        final cached =
            await OfflineSnapshotCache.instance.loadCategories(site.id);
        if (_closed) return;
        if (cached.isNotEmpty) {
          list.assignAll(cached.map(AppLiveCategory.fromLiveCategory));
        }
      }
      if (page == 1 && list.isNotEmpty) {
        handleError(e, showPageError: false);
        if (isNetworkError(e)) {
          try {
            SmartDialog.showToast('网络不可用，当前显示缓存分类');
          } catch (_) {}
        }
      } else {
        handleError(e, showPageError: page == 1);
      }
    } finally {
      loadding = false;
      if (!_closed) pageLoadding.value = false;
    }
  }

  @override
  Future<List<AppLiveCategory>> getData(int page, int pageSize) async {
    var result = await site.liveSite.getCategores();
    if (result.isNotEmpty && OfflineSnapshotCache.instance.enabled) {
      unawaited(OfflineSnapshotCache.instance.saveCategories(site.id, result));
    }

    return result.map((e) => AppLiveCategory.fromLiveCategory(e)).toList();
  }

  @override
  void onClose() {
    _closed = true;
    super.onClose();
  }
}

class AppLiveCategory extends LiveCategory {
  var showAll = false.obs;
  AppLiveCategory({
    required super.id,
    required super.name,
    required super.children,
  }) {
    showAll.value = children.length < 19;
  }

  List<LiveSubCategory> get take15 => children.take(15).toList();

  factory AppLiveCategory.fromLiveCategory(LiveCategory item) {
    return AppLiveCategory(
      children: item.children,
      id: item.id,
      name: item.name,
    );
  }
}
