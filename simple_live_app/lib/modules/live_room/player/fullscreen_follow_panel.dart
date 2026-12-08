import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_category_group.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/rotating_refresh_button.dart';
import 'package:simple_live_app/widgets/scroll_wheel_shield.dart';

int computeFullscreenFollowColumns(
  double innerWidth, {
  required bool isMobile,
}) {
  if (!isMobile) {
    return innerWidth >= 900 ? 3 : (innerWidth >= 540 ? 2 : 1);
  }
  return innerWidth >= 340 ? 2 : 1;
}

class FullscreenFollowLayout {
  final bool isMobile;
  final double panelWidth;
  final int crossAxisCount;
  final double horizontalPadding;
  final double itemSpacing;
  final double rowSpacing;
  final double sectionSpacing;
  final double cardHeight;
  final double groupTitleFontSize;
  final double headerHeight;
  final double filterFontSize;
  final FollowUserItemCompactStyle compactStyle;

  const FullscreenFollowLayout({
    required this.isMobile,
    required this.panelWidth,
    required this.crossAxisCount,
    required this.horizontalPadding,
    required this.itemSpacing,
    required this.rowSpacing,
    required this.sectionSpacing,
    required this.cardHeight,
    required this.groupTitleFontSize,
    required this.headerHeight,
    required this.filterFontSize,
    required this.compactStyle,
  });
}

FullscreenFollowLayout computeFullscreenFollowLayout(
  Size screenSize,
  EdgeInsets padding, {
  required bool isMobile,
}) {
  final usableWidth =
      (screenSize.width - padding.left - padding.right).clamp(180.0, double.infinity);
  if (!isMobile) {
    final maxPanelWidth = math.max(320.0, usableWidth * 0.85);
    final panelWidth = (usableWidth * 0.56)
        .clamp(460.0, 1140.0)
        .clamp(280.0, maxPanelWidth);
    const horizontalPadding = 20.0;
    const itemSpacing = 14.0;
    const rowSpacing = 10.0;
    const sectionSpacing = 18.0;
    final innerWidth = panelWidth - horizontalPadding * 2;
    return FullscreenFollowLayout(
      isMobile: false,
      panelWidth: panelWidth.toDouble(),
      crossAxisCount:
          computeFullscreenFollowColumns(innerWidth, isMobile: false),
      horizontalPadding: horizontalPadding,
      itemSpacing: itemSpacing,
      rowSpacing: rowSpacing,
      sectionSpacing: sectionSpacing,
      cardHeight: 68.0,
      groupTitleFontSize: 16.5,
      headerHeight: 52.0,
      filterFontSize: 13.0,
      compactStyle: const FollowUserItemCompactStyle(
        avatarSize: 44,
        titleFontSize: 15.0,
        metaFontSize: 12.5,
        siteLogoSize: 16,
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        borderRadius: 12,
        avatarSpacing: 12,
        outlined: false,
      ),
    );
  }
  final maxPanelWidth = math.max(240.0, usableWidth * 0.62);
  final panelWidth = (usableWidth * 0.52)
      .clamp(280.0, 520.0)
      .clamp(240.0, maxPanelWidth);
  const horizontalPadding = 10.0;
  const itemSpacing = 8.0;
  const rowSpacing = 6.0;
  const sectionSpacing = 12.0;
  final innerWidth = panelWidth - horizontalPadding * 2;
  return FullscreenFollowLayout(
    isMobile: true,
    panelWidth: panelWidth.toDouble(),
    crossAxisCount: computeFullscreenFollowColumns(innerWidth, isMobile: true),
    horizontalPadding: horizontalPadding,
    itemSpacing: itemSpacing,
    rowSpacing: rowSpacing,
    sectionSpacing: sectionSpacing,
    cardHeight: 52.0,
    groupTitleFontSize: 13.5,
    headerHeight: 42.0,
    filterFontSize: 11.5,
    compactStyle: const FollowUserItemCompactStyle(
      avatarSize: 32,
      titleFontSize: 12.5,
      metaFontSize: 10.5,
      siteLogoSize: 13,
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      borderRadius: 9,
      avatarSpacing: 8,
      outlined: false,
    ),
  );
}

/// 抽屉滑入时整块面板的横向位移，对齐到**设备像素**。
///
/// `SlideTransition` 给的是分数像素位移：缓动曲线尾段每帧只挪零点几像素，
/// 面板里所有文字都会以不同的亚像素相位重新栅格化。视觉上就是“列表看着已经
/// 展开完了，末尾那行时间还在一下一下往右挪”，呼出过程显得不干脆。
///
/// 这里把位移取整到设备像素：
/// * 相邻两帧的差值恒为整数个设备像素，合成器按整像素采样，文字栅格不再重采样；
/// * 亚像素相位固定，不会闪烁、不会微移；
/// * 剩余不足半个设备像素时直接归零，收尾一次落位，不拖尾巴。
double fullscreenFollowSlideOffset({
  required double progress,
  required double travel,
  double devicePixelRatio = 1,
}) {
  if (progress >= 1) return 0;
  final remaining = (1 - progress.clamp(0.0, 1.0)) * travel;
  if (remaining <= 0) return 0;
  final dpr = (devicePixelRatio.isFinite && devicePixelRatio > 0)
      ? devicePixelRatio
      : 1.0;
  final devicePixels = (remaining * dpr).roundToDouble();
  if (devicePixels <= 0) return 0;
  return devicePixels / dpr;
}

/// 常驻抽屉的轻量复位与过渡状态句柄：清搜索、清分类并回顶，不触发整棵列表重建。
class FullscreenFollowPanelViewController {
  VoidCallback? _onReset;
  VoidCallback? _onTransitionEnded;
  final ValueNotifier<bool> _visibleNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _transitioningNotifier = ValueNotifier<bool>(false);

  bool get isVisible => _visibleNotifier.value;
  bool get isTransitioning => _transitioningNotifier.value;

  void _setVisible(bool value) {
    if (_visibleNotifier.value == value) return;
    _visibleNotifier.value = value;
  }

  void _setTransitioning(bool value) {
    if (_transitioningNotifier.value == value) return;
    _transitioningNotifier.value = value;
    if (!value) _onTransitionEnded?.call();
  }

  /// 列表尚未挂载时为空操作。
  void reset() => _onReset?.call();

  void dispose() {
    _onReset = null;
    _onTransitionEnded = null;
    _visibleNotifier.dispose();
    _transitioningNotifier.dispose();
  }
}

class _FollowGroups {
  _FollowGroups(this.groups, this.siteOrder);

  final List<MapEntry<String, List<FollowUser>>> groups;
  final List<String> siteOrder;
  final _sorted = <String, List<FollowUser>>{};

  List<FollowUser> sorted(MapEntry<String, List<FollowUser>> group) =>
      _sorted.putIfAbsent(
        group.key,
        () => sortFollowCategoryMembers(group.value, siteOrder),
      );
}

class _FollowRowEntry {
  const _FollowRowEntry(
    this.group,
    this.groupIndex,
    this.offset, {
    required this.isLastInGroup,
  });

  final MapEntry<String, List<FollowUser>> group;
  final int groupIndex;
  final int offset;
  final bool isLastInGroup;
}

class _FollowRows {
  _FollowRows(_FollowGroups data, int columns) {
    final groups = data.groups;
    for (var i = 0; i < groups.length; i++) {
      final group = groups[i];
      rows.add(_FollowRowEntry(group, i, -1, isLastInGroup: false));
      final count = group.value.length;
      for (var offset = 0; offset < count; offset += columns) {
        rows.add(
          _FollowRowEntry(
            group,
            i,
            offset,
            isLastInGroup: offset + columns >= count,
          ),
        );
      }
    }
  }

  final rows = <_FollowRowEntry>[];
}

class FullscreenFollowPanel extends StatefulWidget {
  final LiveRoomController controller;
  final bool fromLeft;
  final bool isMobile;
  final void Function(Site site, String roomId) onSelectRoom;
  final VoidCallback? onClose;
  final bool showHeader;
  final bool glassSurface;
  final FullscreenFollowPanelViewController? viewController;
  final double listCacheExtent;

  const FullscreenFollowPanel({
    super.key,
    required this.controller,
    required this.fromLeft,
    required this.isMobile,
    required this.onSelectRoom,
    this.onClose,
    this.showHeader = true,
    this.glassSurface = false,
    this.viewController,
    this.listCacheExtent = 260.0,
  });

  @override
  State<FullscreenFollowPanel> createState() => _FullscreenFollowPanelState();
}

class _FullscreenFollowPanelState extends State<FullscreenFollowPanel> {
  static final List<FollowUserTag> _builtinTags = [
    FollowUserTag(id: '1', tag: '直播中', userId: []),
  ];

  String _selectedFilterId = '1';
  String? _selectedCategory;
  final List<String> _categoryOrder = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = '';
  bool _mobileSearchVisible = false;
  late final FollowService _service;
  late final Worker _sourceWorker;
  late Worker _activeRoomWorker;
  final _bodyRevision = ValueNotifier<int>(0);
  Timer? _hiddenFlushTimer;
  bool _sourceDirty = true;
  bool _roomDirty = false;
  bool _updateScheduled = false;
  String? _snapshotFilter;
  String _activeFilterId = '1';
  late List<FollowUserTag> _tags;
  late Map<String, List<FollowUser>> _groupsByName;
  late Set<String> _liveIds;
  _FollowGroups? _allGroups;
  _FollowGroups? _visibleGroups;
  (String?, String)? _visibleKey;
  (_FollowGroups, int)? _rowsKey;
  _FollowRows? _rows;

  bool get _isTransitioning =>
      widget.viewController?._transitioningNotifier.value ?? false;

  bool get _isVisible =>
      widget.viewController?._visibleNotifier.value ?? true;

  @override
  void initState() {
    super.initState();
    _service = FollowService.instance;
    _attachViewController();
    _sourceWorker = everAll([
      _service.followList,
      _service.liveList,
      _service.followTagList,
      if (Get.isRegistered<AppSettingsController>())
        AppSettingsController.instance.siteSort,
    ], (_) {
      _sourceDirty = true;
      _scheduleBodyUpdate();
    });
    _attachRoomWorker();
  }

  @override
  void didUpdateWidget(covariant FullscreenFollowPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewController, widget.viewController)) {
      _detachViewController(oldWidget.viewController);
      _attachViewController();
    }
    if (!identical(oldWidget.controller, widget.controller)) {
      _activeRoomWorker.dispose();
      _attachRoomWorker();
      _roomDirty = true;
      _scheduleBodyUpdate();
    }
  }

  void _attachRoomWorker() {
    _activeRoomWorker = everAll([
      widget.controller.rxSite,
      widget.controller.rxRoomId,
    ], (_) {
      _roomDirty = true;
      _scheduleBodyUpdate();
    });
  }

  void _attachViewController() {
    widget.viewController?._onReset = _resetView;
    widget.viewController?._onTransitionEnded = _scheduleBodyUpdate;
  }

  void _detachViewController(FullscreenFollowPanelViewController? controller) {
    controller?._onReset = null;
    controller?._onTransitionEnded = null;
  }

  void _scheduleBodyUpdate() {
    if ((!_sourceDirty && !_roomDirty) || _isTransitioning) {
      return;
    }
    if (!_isVisible) {
      _hiddenFlushTimer ??= Timer(const Duration(milliseconds: 300), () {
        _hiddenFlushTimer = null;
        if (!mounted ||
            (!_sourceDirty && !_roomDirty) ||
            _isTransitioning ||
            _isVisible) {
          return;
        }
        _bodyRevision.value++;
      });
      return;
    }
    _hiddenFlushTimer?.cancel();
    _hiddenFlushTimer = null;
    if (_updateScheduled) return;
    _updateScheduled = true;
    scheduleMicrotask(() {
      _updateScheduled = false;
      if (mounted &&
          (_sourceDirty || _roomDirty) &&
          !_isTransitioning &&
          _isVisible) {
        _bodyRevision.value++;
      }
    });
  }

  void _jumpToTop() {
    if (_scrollController.hasClients &&
        (_scrollController.offset != 0 ||
            _scrollController.position.isScrollingNotifier.value)) {
      _scrollController.jumpTo(0);
    }
  }

  /// 再次打开时恢复初始视图；无历史状态时不触发重建。
  void _resetView() {
    final hadFilterState = _searchQuery.isNotEmpty ||
        _searchController.text.isNotEmpty ||
        _selectedCategory != null ||
        _mobileSearchVisible;
    _searchController.clear();
    _searchFocusNode.unfocus();
    if (hadFilterState) {
      setState(() {
        _searchQuery = '';
        _selectedCategory = null;
        _mobileSearchVisible = false;
      });
    }
    _jumpToTop();
  }

  @override
  void dispose() {
    _hiddenFlushTimer?.cancel();
    _hiddenFlushTimer = null;
    _detachViewController(widget.viewController);
    _sourceWorker.dispose();
    _activeRoomWorker.dispose();
    _bodyRevision.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  List<FollowUserTag> _allFilterTags(FollowService service) {
    final result = List<FollowUserTag>.from(_builtinTags);
    for (final tag in service.followTagList) {
      if (!result.any((existing) => existing.id == tag.id)) {
        result.add(tag);
      }
    }
    return result;
  }

  List<FollowUser> _filteredUsers(
    FollowService service,
    List<FollowUserTag> tags,
    String activeFilterId,
  ) {
    if (activeFilterId == '1') {
      return service.liveList.toList();
    }
    final tag = tags.firstWhereOrNull((t) => t.id == activeFilterId);
    if (tag == null) {
      return service.liveList.toList();
    }
    final ids = tag.userId.toSet();
    return service.followList.where((user) => ids.contains(user.id)).toList();
  }

  Map<String, int> _liveCounts(Map<String, List<FollowUser>> groups) => {
        for (final entry in groups.entries)
          entry.key: entry.value.where((u) => _liveIds.contains(u.id)).length,
      };

  void _refreshSnapshot() {
    _roomDirty = false;
    if (_allGroups != null &&
        _snapshotFilter == _selectedFilterId &&
        (!_sourceDirty || _isTransitioning)) {
      return;
    }
    _sourceDirty = false;
    _snapshotFilter = _selectedFilterId;
    _tags = _allFilterTags(_service);
    _activeFilterId =
        _tags.any((t) => t.id == _selectedFilterId) ? _selectedFilterId : '1';
    final users = _filteredUsers(_service, _tags, _activeFilterId)
        .where((user) => Sites.allSites.containsKey(user.siteId));
    _liveIds = {for (final user in _service.liveList) user.id};
    _groupsByName = groupFollowUsersByCategory(users);
    final siteOrder = Get.isRegistered<AppSettingsController>()
        ? AppSettingsController.instance.siteSort.toList()
        : const <String>[];
    _allGroups = _FollowGroups(
      sortFollowCategoryGroups(
        _groupsByName,
        previousOrder: _categoryOrder,
        liveCounts: _liveCounts(_groupsByName),
      ),
      siteOrder,
    );
    _visibleKey = null;
    _visibleGroups = null;
    _rowsKey = null;
    _rows = null;
  }

  _FollowGroups _projectGroups(String? category, String query) {
    if (category == null && query.isEmpty) return _allGroups!;
    final key = (category, query);
    if (_visibleKey == key && _visibleGroups != null) return _visibleGroups!;
    final groups = <String, List<FollowUser>>{};
    for (final entry in _allGroups!.groups) {
      if (category != null && entry.key != category) continue;
      final matchesCategory =
          query.isEmpty || entry.key.toLowerCase().contains(query);
      final members = matchesCategory
          ? entry.value
          : entry.value.where((user) {
              final siteName =
                  Sites.allSites[user.siteId]?.name.toLowerCase() ?? '';
              return user.userName.toLowerCase().contains(query) ||
                  siteName.contains(query);
            }).toList();
      if (members.isNotEmpty) groups[entry.key] = members;
    }
    _visibleKey = key;
    _visibleGroups = _FollowGroups(
      sortFollowCategoryGroups(
        groups,
        previousOrder: List<String>.of(_categoryOrder),
        liveCounts: _liveCounts(groups),
      ),
      _allGroups!.siteOrder,
    );
    return _visibleGroups!;
  }

  _FollowRows _rowsFor(_FollowGroups data, int columns) {
    final cachedKey = _rowsKey;
    if (cachedKey != null &&
        identical(cachedKey.$1, data) &&
        cachedKey.$2 == columns &&
        _rows != null) {
      return _rows!;
    }
    _rowsKey = (data, columns);
    return _rows = _FollowRows(data, columns);
  }

  Color _glassDividerColor(BuildContext context, {bool section = false}) {
    final theme = Theme.of(context);
    if (!widget.glassSurface) {
      return section ? theme.dividerColor.withAlpha(180) : theme.dividerColor;
    }
    final isDark = theme.brightness == Brightness.dark;
    return isDark ? Colors.white.withAlpha(28) : AppColors.lightDivider;
  }

  TextStyle _applyGlassHeadingStyle(BuildContext context, TextStyle? base) {
    if (!widget.glassSurface) return base ?? const TextStyle();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final resolved = base ?? const TextStyle();
    if (!isDark) {
      return resolved.copyWith(color: theme.colorScheme.onSurface);
    }
    return resolved.copyWith(
      color: Colors.white.withAlpha(248),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = computeFullscreenFollowLayout(
      MediaQuery.sizeOf(context),
      MediaQuery.paddingOf(context),
      isMobile: widget.isMobile,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showHeader) ...[
          _buildHeader(context, layout),
          Divider(height: 1, color: _glassDividerColor(context)),
        ],
        if (widget.isMobile && _mobileSearchVisible)
          Padding(
            padding: EdgeInsets.fromLTRB(
              layout.horizontalPadding,
              6,
              layout.horizontalPadding,
              2,
            ),
            child: _buildSearchField(context, compact: true),
          ),
        _buildFilterBar(context, layout),
        Expanded(
          child: _buildBody(context, layout),
        ),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, FullscreenFollowLayout layout) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor =
        widget.glassSurface && isDark ? Colors.white.withAlpha(236) : null;
    final title = Text(
      '关注列表',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _applyGlassHeadingStyle(
        context,
        Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: widget.isMobile ? 14 : 16,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
    final closeIcon = Icon(
      widget.fromLeft ? Icons.close : Icons.arrow_back,
      size: widget.isMobile ? 20 : 21,
      color: iconColor,
    );
    final closeButton = IconButton(
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      onPressed: widget.onClose,
      icon: closeIcon,
      tooltip: '关闭',
    );
    final refreshButton = _buildRefreshButton(
      size: widget.isMobile ? 18 : 20,
      color: iconColor,
    );

    if (!widget.isMobile) {
      final searchSlot = Expanded(
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 250),
            child: _buildSearchField(context, compact: false),
          ),
        ),
      );
      return SizedBox(
        height: layout.headerHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.horizontalPadding),
          child: Row(
            children: widget.fromLeft
                ? [
                    refreshButton,
                    const SizedBox(width: 8),
                    title,
                    const SizedBox(width: 12),
                    searchSlot,
                    const SizedBox(width: 4),
                    closeButton,
                  ]
                : [
                    closeButton,
                    const SizedBox(width: 4),
                    title,
                    const SizedBox(width: 12),
                    searchSlot,
                    const SizedBox(width: 4),
                    refreshButton,
                  ],
          ),
        ),
      );
    }

    final searchToggle = _buildMobileSearchButton();
    return SizedBox(
      height: layout.headerHeight,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: layout.horizontalPadding),
        child: Row(
          children: widget.fromLeft
              ? [
                  refreshButton,
                  searchToggle,
                  const SizedBox(width: 6),
                  Expanded(child: title),
                  closeButton,
                ]
              : [
                  closeButton,
                  const SizedBox(width: 4),
                  Expanded(child: title),
                  searchToggle,
                  refreshButton,
                ],
        ),
      ),
    );
  }

  Widget _buildMobileSearchButton() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final active = _mobileSearchVisible || _searchQuery.isNotEmpty;
    return IconButton(
      key: const ValueKey('fs-mobile-search-toggle'),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      tooltip: '搜索',
      icon: Icon(
        _mobileSearchVisible ? Icons.search_off : Icons.search,
        size: 19,
        color: active
            ? Theme.of(context).colorScheme.primary
            : (widget.glassSurface && isDark
                ? Colors.white.withAlpha(220)
                : null),
      ),
      onPressed: () {
        setState(() {
          if (_mobileSearchVisible) {
            _mobileSearchVisible = false;
            _searchController.clear();
            _searchQuery = '';
            _searchFocusNode.unfocus();
            _jumpToTop();
          } else {
            _mobileSearchVisible = true;
          }
        });
      },
    );
  }

  Widget _buildSearchField(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final fillColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(22) : AppColors.lightCanvas)
        : (isDark
            ? colorScheme.surfaceContainerHighest.withAlpha(70)
            : AppColors.lightHover.withAlpha(140));
    final rimColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(40) : AppColors.lightDivider)
        : (isDark
            ? theme.dividerColor.withAlpha(30)
            : AppColors.lightDivider);
    final hintColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(165) : AppColors.lightSecondaryText)
        : AppColors.secondaryText(context);
    final iconColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(185) : AppColors.lightSecondaryText)
        : (isDark ? null : AppColors.lightSecondaryText);
    return SizedBox(
      height: 34,
      child: TextField(
        key: const ValueKey('fs-search-field'),
        controller: _searchController,
        focusNode: _searchFocusNode,
        autofocus: false,
        style: TextStyle(
          fontSize: compact ? 12.5 : 13.0,
          color: widget.glassSurface && isDark ? Colors.white : null,
        ),
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: fillColor,
          hintText: '搜索主播 / 分类',
          hintStyle: TextStyle(
            fontSize: compact ? 12 : 12.5,
            color: hintColor,
          ),
          prefixIcon: Icon(Icons.search, size: 17, color: iconColor),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: 32,
          ),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('fs-search-clear'),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 30, height: 30),
                  icon: Icon(Icons.close, size: 15, color: iconColor),
                  tooltip: '清空搜索',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                    _jumpToTop();
                  },
                ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(
              color: rimColor,
              width: 0.8,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(
              color: colorScheme.primary.withAlpha(160),
              width: 1.0,
            ),
          ),
        ),
        onChanged: (value) {
          if (_searchQuery == value) return;
          setState(() => _searchQuery = value);
          _jumpToTop();
        },
      ),
    );
  }

  Widget _buildRefreshButton({double size = 18, Color? color}) {
    return Obx(() {
      final updating = FollowService.instance.updating.value;
      return RotatingRefreshButton(
        refreshing: updating,
        iconSize: size,
        color: color,
        tooltip: '刷新关注状态',
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        visibilityListenable: widget.viewController?._visibleNotifier,
        onPressed: () => unawaited(FollowService.instance.refreshManual()),
      );
    });
  }

  Widget _buildFilterBar(
      BuildContext context, FullscreenFollowLayout layout) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Obx(() {
      final tags = _allFilterTags(FollowService.instance);
      final hasCustomTags = tags.length > 1;
      if (!hasCustomTags && widget.showHeader) {
        return const SizedBox.shrink();
      }
      final activeId =
          tags.any((t) => t.id == _selectedFilterId) ? _selectedFilterId : '1';
      return Padding(
        padding: EdgeInsets.fromLTRB(
          layout.horizontalPadding,
          widget.isMobile ? 6 : 10,
          layout.horizontalPadding,
          widget.isMobile ? 4 : 6,
        ),
        child: Row(
          children: [
            if (hasCustomTags)
              Expanded(
                child: SingleChildScrollView(
                  key: const ValueKey('fs-status-filter-bar'),
                  scrollDirection: Axis.horizontal,
                  child: Wrap(
                    spacing: widget.isMobile ? 8 : 10,
                    children: tags.map((option) {
                      final selected = option.id == activeId;
                      final pillColor = widget.glassSurface
                          ? (selected
                              ? (isDark
                                  ? colorScheme.primary.withAlpha(68)
                                  : AppColors.lightSelected)
                              : (isDark
                                  ? Colors.white.withAlpha(14)
                                  : AppColors.lightSurface))
                          : (selected
                              ? (isDark
                                  ? colorScheme.primary.withAlpha(24)
                                  : AppColors.lightSelected)
                              : null);
                      final borderColor = widget.glassSurface
                          ? (selected
                              ? (isDark
                                  ? colorScheme.primary.withAlpha(210)
                                  : AppColors.lightAccent)
                              : (isDark
                                  ? Colors.white.withAlpha(58)
                                  : AppColors.lightOutline))
                          : (selected
                              ? (isDark
                                  ? (theme.textTheme.bodyMedium?.color ??
                                      colorScheme.primary)
                                  : AppColors.lightAccent)
                              : (isDark ? Colors.grey : AppColors.lightOutline));
                      final labelColor = widget.glassSurface
                          ? (selected
                              ? (isDark ? Colors.white : AppColors.lightAccent)
                              : (isDark
                                  ? Colors.white.withAlpha(200)
                                  : AppColors.lightSecondaryText))
                          : (selected
                              ? (isDark
                                  ? theme.textTheme.bodyMedium?.color
                                  : AppColors.lightText)
                              : AppColors.secondaryText(context));
                      return InkWell(
                        borderRadius: AppStyle.radius24,
                        onTap: () {
                          if (_selectedFilterId == option.id) return;
                          setState(() => _selectedFilterId = option.id);
                          _jumpToTop();
                        },
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: widget.isMobile ? 10 : 12,
                            vertical: widget.isMobile ? 3 : 4,
                          ),
                          decoration: BoxDecoration(
                            color: pillColor,
                            border: Border.all(color: borderColor),
                            borderRadius: AppStyle.radius24,
                          ),
                          child: Text(
                            option.tag,
                            style: TextStyle(
                              fontSize: layout.filterFontSize,
                              color: labelColor,
                              fontWeight: selected
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              )
            else
              const Spacer(),
            if (!widget.showHeader) ...[
              const SizedBox(width: 4),
              if (widget.isMobile) _buildMobileSearchButton(),
              _buildRefreshButton(size: 18),
            ],
          ],
        ),
      );
    });
  }

  Widget _buildCategoryBar(
    BuildContext context,
    FullscreenFollowLayout layout,
    List<MapEntry<String, List<FollowUser>>> groups,
    String? effectiveCategory, {
    required bool hasFilterBar,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final chipFontSize = widget.isMobile ? 11.0 : 12.0;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
    final chipBarHeight =
        ((widget.isMobile ? 26.0 : 30.0) * (1 + (textScale - 1) * 0.45))
            .ceilToDouble();

    Widget buildChip({
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      final fill = widget.glassSurface
          ? (selected
              ? (isDark
                  ? colorScheme.primary.withAlpha(76)
                  : AppColors.lightSelected)
              : (isDark
                  ? Colors.white.withAlpha(20)
                  : AppColors.lightHover.withAlpha(185)))
          : (selected
              ? (isDark
                  ? colorScheme.primary.withAlpha(32)
                  : AppColors.lightSelected)
              : (isDark
                  ? colorScheme.surfaceContainerHighest.withAlpha(55)
                  : AppColors.lightHover.withAlpha(185)));
      final labelColor = selected
          ? (widget.glassSurface && isDark ? Colors.white : colorScheme.primary)
          : (widget.glassSurface
              ? (isDark ? Colors.white.withAlpha(220) : AppColors.lightText)
              : (isDark
                  ? theme.textTheme.bodyMedium?.color?.withAlpha(205)
                  : AppColors.lightText));
      return DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(14),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Center(
            widthFactor: 1.0,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.isMobile ? 9 : 11,
                vertical: widget.isMobile ? 4 : 5,
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: chipFontSize,
                  color: labelColor,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        layout.horizontalPadding,
        hasFilterBar ? 2 : (widget.isMobile ? 8 : 10),
        layout.horizontalPadding,
        widget.isMobile ? 4 : 6,
      ),
      child: SizedBox(
        height: chipBarHeight,
        child: ListView.separated(
          key: const ValueKey('fs-category-filter-bar'),
          scrollDirection: Axis.horizontal,
          itemCount: groups.length + 1,
          separatorBuilder: (_, __) => SizedBox(width: widget.isMobile ? 6 : 8),
          itemBuilder: (_, index) {
            if (index == 0) {
              return buildChip(
                label: '全部分类',
                selected: effectiveCategory == null,
                onTap: () {
                  if (_selectedCategory == null) return;
                  setState(() => _selectedCategory = null);
                  _jumpToTop();
                },
              );
            }
            final group = groups[index - 1];
            return buildChip(
              label: '${group.key} ${group.value.length}',
              selected: effectiveCategory == group.key,
              onTap: () {
                final next = effectiveCategory == group.key ? null : group.key;
                setState(() => _selectedCategory = next);
                _jumpToTop();
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildUserCard(
    FollowUser item,
    FollowUserItemCompactStyle cardStyle,
    String activeSiteId,
    String activeRoomId,
    ValueListenable<bool>? deferAvatarFetch,
  ) {
    return FollowUserItem(
      key: ValueKey('fs-item-${item.id}'),
      item: item,
      compactStyle: cardStyle,
      deferAvatarFetch: deferAvatarFetch,
      playing: activeSiteId == item.siteId && activeRoomId == item.roomId,
      onTap: () {
        final site = Sites.allSites[item.siteId];
        if (site == null) return;
        widget.onSelectRoom(site, item.roomId);
      },
    );
  }

  Widget _buildBody(BuildContext context, FullscreenFollowLayout layout) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ValueListenableBuilder<int>(
      valueListenable: _bodyRevision,
      builder: (context, _, __) {
        _refreshSnapshot();
        final allData = _allGroups!;
        final effectiveCategory = _selectedCategory != null &&
                _groupsByName.containsKey(_selectedCategory)
            ? _selectedCategory
            : null;
        final query = _searchQuery.trim().toLowerCase();
        final visibleData = _projectGroups(effectiveCategory, query);
        final activeSiteId = widget.controller.rxSite.value.id;
        final activeRoomId = widget.controller.rxRoomId.value;
        final textScale =
            MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
        final effectiveCardHeight =
            (layout.cardHeight * (1 + (textScale - 1) * 0.65)).ceilToDouble();
        final cardStyle = layout.compactStyle.copyWith(
          showStatusText: _activeFilterId != '1',
          glassSurface: widget.glassSurface,
        );
        final hasFilterBar = _tags.length > 1 || !widget.showHeader;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (allData.groups.length >= 2)
              _buildCategoryBar(
                context,
                layout,
                allData.groups,
                effectiveCategory,
                hasFilterBar: hasFilterBar,
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _service.loadData,
                child: RepaintBoundary(
                  child: LayoutBuilder(
                    builder: (_, constraints) {
                      final innerWidth =
                          (constraints.maxWidth - layout.horizontalPadding * 2)
                              .clamp(0.0, double.infinity);
                      final cols = computeFullscreenFollowColumns(
                        innerWidth,
                        isMobile: widget.isMobile,
                      );
                      final rowsModel = _rowsFor(visibleData, cols);
                      final rows = rowsModel.rows;
                      final headerContentHeight = math.max(
                        widget.isMobile ? 20.0 : 24.0,
                        (layout.groupTitleFontSize * 1.45 * textScale)
                            .ceilToDouble(),
                      );
                      final firstHeaderTop = widget.isMobile ? 6.0 : 10.0;
                      final headerBottom = widget.isMobile ? 6.0 : 10.0;

                      return CustomScrollView(
                        controller: _scrollController,
                        cacheExtent: widget.listCacheExtent,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (rows.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: (query.isNotEmpty ||
                                      effectiveCategory != null)
                                  ? _buildFilteredEmptyState(context)
                                  : Obx(
                                      () => _buildEmptyState(
                                        context,
                                        _service,
                                        _activeFilterId,
                                      ),
                                    ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.only(bottom: 16),
                              sliver: SliverVariedExtentList.builder(
                                itemCount: rows.length,
                                addAutomaticKeepAlives: false,
                                itemExtentBuilder: (index, _) {
                                  if (index < 0 || index >= rows.length) {
                                    return null;
                                  }
                                  final row = rows[index];
                                  if (row.offset < 0) {
                                    final topPad = row.groupIndex == 0
                                        ? firstHeaderTop
                                        : layout.sectionSpacing;
                                    return topPad +
                                        headerContentHeight +
                                        headerBottom;
                                  }
                                  return effectiveCardHeight +
                                      (row.isLastInGroup
                                          ? 0.0
                                          : layout.rowSpacing);
                                },
                                itemBuilder: (_, index) {
                                  final row = rows[index];
                                  if (row.offset < 0) {
                                    final topPad = row.groupIndex == 0
                                        ? firstHeaderTop
                                        : layout.sectionSpacing;
                                    return Padding(
                                      key: ValueKey(
                                          'fs-group-${row.group.key}'),
                                      padding: EdgeInsets.fromLTRB(
                                        layout.horizontalPadding,
                                        topPad,
                                        layout.horizontalPadding,
                                        headerBottom,
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: widget.isMobile ? 3 : 3.5,
                                            height: widget.isMobile ? 13 : 16,
                                            decoration: BoxDecoration(
                                              color: colorScheme.primary,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '${row.group.key} ${row.group.value.length}人',
                                            style: _applyGlassHeadingStyle(
                                              context,
                                              TextStyle(
                                                fontSize:
                                                    layout.groupTitleFontSize,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Divider(
                                              height: 1,
                                              thickness: 0.8,
                                              color: _glassDividerColor(
                                                context,
                                                section: true,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }

                                  final members = visibleData.sorted(row.group);
                                  final deferAvatar = widget
                                      .viewController?._transitioningNotifier;
                                  return Padding(
                                    padding: EdgeInsets.only(
                                      left: layout.horizontalPadding,
                                      right: layout.horizontalPadding,
                                      bottom: row.isLastInGroup
                                          ? 0.0
                                          : layout.rowSpacing,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (var col = 0; col < cols; col++) ...[
                                          if (col > 0)
                                            SizedBox(width: layout.itemSpacing),
                                          if (row.offset + col < members.length)
                                            Expanded(
                                              child: _buildUserCard(
                                                members[row.offset + col],
                                                cardStyle,
                                                activeSiteId,
                                                activeRoomId,
                                                deferAvatar,
                                              ),
                                            )
                                          else
                                            const Expanded(
                                              child: SizedBox.shrink(),
                                            ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFilteredEmptyState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '未找到匹配的主播',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: isDark
                        ? (widget.glassSurface
                            ? Colors.white.withAlpha(210)
                            : Colors.grey)
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _searchQuery = '';
                  _selectedCategory = null;
                });
                _jumpToTop();
              },
              child: const Text('清除筛选'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    FollowService service,
    String activeId,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final unresolvedStatus = !service.updating.value &&
        service.followList.any((item) => item.liveStatus.value == 0);
    final String message;
    if (unresolvedStatus) {
      message = '关注记录仍在，直播状态暂未获取';
    } else if (activeId == '1' && service.followList.isNotEmpty) {
      message = '暂无直播中的关注主播';
    } else {
      message = '暂无关注主播';
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: isDark
                        ? (widget.glassSurface
                            ? Colors.white.withAlpha(210)
                            : Colors.grey)
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => service.loadData(),
              child: const Text('刷新'),
            ),
          ],
        ),
      ),
    );
  }
}

Iterable<String> _collectFirstScreenAvatarUrls(
  FollowService service, {
  int limit = 24,
}) sync* {
  final users =
      service.liveList.where((user) => Sites.allSites.containsKey(user.siteId));
  final groups = groupFollowUsersByCategory(users);
  if (groups.isEmpty) return;
  final liveIds = {for (final user in service.liveList) user.id};
  final liveCounts = {
    for (final entry in groups.entries)
      entry.key: entry.value.where((u) => liveIds.contains(u.id)).length,
  };
  final sortedGroups = sortFollowCategoryGroups(groups, liveCounts: liveCounts);
  final siteOrder = Get.isRegistered<AppSettingsController>()
      ? AppSettingsController.instance.siteSort.toList()
      : const <String>[];
  var yielded = 0;
  for (final entry in sortedGroups) {
    final members = sortFollowCategoryMembers(entry.value, siteOrder);
    for (final user in members) {
      if (user.face.isEmpty) continue;
      yield user.face;
      yielded++;
      if (yielded >= limit) return;
    }
  }
}

/// 预烘焙玻璃底色与边缘阴影纹理，避免 Windows Skia/ANGLE 对大面积滑行
/// `LinearGradient` 逐帧触发渐变着色器重编与显存暴涨。
class _GlassGradientCache {
  static const int _maxEntries = 8;
  static final Map<Object, ui.Image> _panelCache = <Object, ui.Image>{};
  static final Map<Object, ui.Image> _shadowCache = <Object, ui.Image>{};
  static final Set<Object> _pendingKeys = <Object>{};

  static void _storeImage(
    Map<Object, ui.Image> cache,
    Object key,
    ui.Image image,
  ) {
    if (cache.length >= _maxEntries) {
      cache.remove(cache.keys.first);
    }
    cache[key] = image;
  }

  static void _decodeRgba({
    required Object key,
    required Uint8List pixels,
    required int width,
    required int height,
    required Map<Object, ui.Image> cache,
    required VoidCallback onReady,
  }) {
    _pendingKeys.add(key);
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      (image) {
        _pendingKeys.remove(key);
        _storeImage(cache, key, image);
        onReady();
      },
    );
  }

  static ui.Image? panelImage({
    required bool isDark,
    required bool fromLeft,
    required Color baseStart,
    required Color baseEnd,
    required Color sheenStart,
    required Color sheenEnd,
    required VoidCallback onReady,
  }) {
    final key = (
      isDark,
      fromLeft,
      baseStart.toARGB32(),
      baseEnd.toARGB32(),
      sheenStart.toARGB32(),
      sheenEnd.toARGB32(),
    );
    final cached = _panelCache[key];
    if (cached != null) return cached;
    if (_pendingKeys.contains(key)) return null;

    const size = 64;
    final pixels = Uint8List(size * size * 4);
    var offset = 0;
    for (var y = 0; y < size; y++) {
      final v = y / (size - 1);
      for (var x = 0; x < size; x++) {
        final u = x / (size - 1);
        final tBase = fromLeft ? (1.0 - u) : u;
        final br = baseStart.r + (baseEnd.r - baseStart.r) * tBase;
        final bg = baseStart.g + (baseEnd.g - baseStart.g) * tBase;
        final bb = baseStart.b + (baseEnd.b - baseStart.b) * tBase;
        final ba = baseStart.a + (baseEnd.a - baseStart.a) * tBase;

        final tSheen = (u + v) * 0.5;
        final double sr;
        final double sg;
        final double sb;
        final double sa;
        if (tSheen <= 0.36) {
          sr = sheenStart.r;
          sg = sheenStart.g;
          sb = sheenStart.b;
          sa = sheenStart.a * (1.0 - tSheen / 0.36);
        } else {
          sr = sheenEnd.r;
          sg = sheenEnd.g;
          sb = sheenEnd.b;
          sa = sheenEnd.a * ((tSheen - 0.36) / 0.64);
        }

        final outA = sa + ba * (1.0 - sa);
        final invOutA = outA > 0 ? 1.0 / outA : 0.0;
        final outR = (sr * sa + br * ba * (1.0 - sa)) * invOutA;
        final outG = (sg * sa + bg * ba * (1.0 - sa)) * invOutA;
        final outB = (sb * sa + bb * ba * (1.0 - sa)) * invOutA;

        pixels[offset++] = (outR * 255).round().clamp(0, 255);
        pixels[offset++] = (outG * 255).round().clamp(0, 255);
        pixels[offset++] = (outB * 255).round().clamp(0, 255);
        pixels[offset++] = (outA * 255).round().clamp(0, 255);
      }
    }

    _decodeRgba(
      key: key,
      pixels: pixels,
      width: size,
      height: size,
      cache: _panelCache,
      onReady: onReady,
    );
    return null;
  }

  static ui.Image? shadowImage({
    required bool isDark,
    required bool fromLeft,
    required VoidCallback onReady,
  }) {
    final key = ('shadow', isDark, fromLeft);
    final cached = _shadowCache[key];
    if (cached != null) return cached;
    if (_pendingKeys.contains(key)) return null;

    const width = 32;
    final maxAlpha = isDark ? 68 : 26;
    final pixels = Uint8List(width * 4);
    var offset = 0;
    for (var x = 0; x < width; x++) {
      final t = x / (width - 1);
      final alpha =
          ((fromLeft ? (1.0 - t) : t) * maxAlpha).round().clamp(0, 255);
      pixels[offset++] = 0;
      pixels[offset++] = 0;
      pixels[offset++] = 0;
      pixels[offset++] = alpha;
    }

    _decodeRgba(
      key: key,
      pixels: pixels,
      width: width,
      height: 1,
      cache: _shadowCache,
      onReady: onReady,
    );
    return null;
  }
}

/// 播放器内常驻复用的全屏关注抽屉浮层，脱离模态弹窗路由并复用整棵关注列表树。
class FullscreenFollowDrawerOverlay extends StatefulWidget {
  final LiveRoomController controller;

  const FullscreenFollowDrawerOverlay({
    super.key,
    required this.controller,
  });

  @override
  State<FullscreenFollowDrawerOverlay> createState() =>
      _FullscreenFollowDrawerOverlayState();
}

class _FullscreenFollowDrawerOverlayState
    extends State<FullscreenFollowDrawerOverlay>
    with SingleTickerProviderStateMixin {
  static const Duration _openDuration = Duration(milliseconds: 200);
  static const Duration _closeDuration = Duration(milliseconds: 165);

  late final AnimationController _animController;
  late final FullscreenFollowPanelViewController _panelViewController;
  late final bool _isMobile;
  late Widget _panel;
  late Worker _openWorker;
  late Animation<double> _slideAnimation;
  Timer? _prewarmTimer;
  bool _mounted = false;
  bool _visible = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: _openDuration,
    )..addStatusListener(_onAnimStatus);
    _isMobile = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    _panelViewController = FullscreenFollowPanelViewController();
    _panel = _buildPanel();
    _openWorker = ever<bool>(
      widget.controller.followDrawerOpen,
      _onOpenChanged,
    );
    if (widget.controller.followDrawerOpen.value) {
      _mounted = true;
      _visible = true;
      _opening = true;
      _slideAnimation = const AlwaysStoppedAnimation<double>(1.0);
      _animController.value = 1.0;
      _panelViewController._setVisible(true);
    } else {
      _slideAnimation = const AlwaysStoppedAnimation<double>(0.0);
      if (Get.isRegistered<FollowService>()) {
        _prewarmTimer = Timer(
          const Duration(milliseconds: 1200),
          _runIdlePrewarm,
        );
      }
    }
  }

  /// 面板只构建一次；父级（播放器控件每秒重建）刷新时复用同一实例，
  /// Flutter 会跳过该子树，避免开合动画与播放计时触发整列表重排。
  Widget _buildPanel() {
    return FullscreenFollowPanel(
      controller: widget.controller,
      fromLeft: _isMobile,
      isMobile: _isMobile,
      glassSurface: true,
      viewController: _panelViewController,
      listCacheExtent: 260,
      onClose: () => widget.controller.closeFollowDrawer(),
      onSelectRoom: (site, roomId) {
        widget.controller.closeFollowDrawer();
        widget.controller.resetRoom(site, roomId);
      },
    );
  }

  void _onTextureReady() {
    if (mounted) setState(() {});
  }

  (Color, Color, Color, Color) _panelGradientColors(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    if (isDark) {
      return (
        const Color.fromARGB(166, 15, 20, 29),
        const Color.fromARGB(202, 10, 14, 22),
        Colors.white.withAlpha(18),
        Colors.white.withAlpha(6),
      );
    }
    return (
      AppColors.lightSurface.withAlpha(242),
      AppColors.lightCanvas.withAlpha(248),
      AppColors.lightSurface.withAlpha(40),
      AppColors.lightHover.withAlpha(20),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final (baseStart, baseEnd, sheenStart, sheenEnd) =
        _panelGradientColors(theme);
    _GlassGradientCache.panelImage(
      isDark: isDark,
      fromLeft: _isMobile,
      baseStart: baseStart,
      baseEnd: baseEnd,
      sheenStart: sheenStart,
      sheenEnd: sheenEnd,
      onReady: _onTextureReady,
    );
    _GlassGradientCache.shadowImage(
      isDark: isDark,
      fromLeft: _isMobile,
      onReady: _onTextureReady,
    );
  }

  @override
  void didUpdateWidget(covariant FullscreenFollowDrawerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _openWorker.dispose();
      _openWorker = ever<bool>(
        widget.controller.followDrawerOpen,
        _onOpenChanged,
      );
      _panel = _buildPanel();
    }
  }

  void _runIdlePrewarm() {
    if (!mounted || !Get.isRegistered<FollowService>()) return;
    unawaited(
      prewarmFollowAvatars(
        context,
        _collectFirstScreenAvatarUrls(FollowService.instance, limit: 24),
        limit: 24,
      ),
    );
    // 先挂载离屏面板，首次打开只做位移，不再冷建整棵列表。
    if (!_mounted) {
      setState(() => _mounted = true);
    }
  }

  void _animateTo(bool open) {
    final current = _slideAnimation.value.clamp(0.0, 1.0);
    final target = open ? 1.0 : 0.0;
    final distance = (target - current).abs();
    _opening = open;
    if (distance < 1e-4) {
      _slideAnimation = AlwaysStoppedAnimation<double>(target);
      _animController.value = 1.0;
      _onAnimStatus(AnimationStatus.completed);
      return;
    }
    final baseMs =
        open ? _openDuration.inMilliseconds : _closeDuration.inMilliseconds;
    final minMs = open ? 80 : 60;
    final durationMs = (baseMs * distance).round().clamp(minMs, baseMs);
    _animController.duration = Duration(milliseconds: durationMs);
    _slideAnimation = Tween<double>(begin: current, end: target).animate(
      CurvedAnimation(
        parent: _animController,
        curve: Curves.easeOutCubic,
      ),
    );
    _panelViewController._setTransitioning(true);
    _animController.forward(from: 0);
  }

  void _onOpenChanged(bool open) {
    if (!mounted) return;
    if (open) {
      _prewarmTimer?.cancel();
      if (_visible) {
        if (!_opening ||
            (!_animController.isAnimating && _slideAnimation.value < 1.0)) {
          // 缩回途中再次打开：保持“每次打开都是初始视图”的既有行为。
          _panelViewController.reset();
          _animateTo(true);
        }
        return;
      }
      setState(() {
        _mounted = true;
        _visible = true;
      });
      _panelViewController._setVisible(true);
      _animateTo(true);
    } else {
      if (!_visible) return;
      if (!_opening && _animController.isAnimating) return;
      FocusManager.instance.primaryFocus?.unfocus();
      _animateTo(false);
    }
  }

  void _onAnimStatus(AnimationStatus status) {
    if (!mounted || status != AnimationStatus.completed) return;
    if (!_opening) {
      if (_visible) {
        setState(() => _visible = false);
      }
      _panelViewController._setVisible(false);
      _panelViewController.reset();
    }
    _panelViewController._setTransitioning(false);
  }

  @override
  void dispose() {
    _prewarmTimer?.cancel();
    _openWorker.dispose();
    _panelViewController.dispose();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_mounted) {
      return const Positioned.fill(child: SizedBox.shrink());
    }
    final isMobile = _isMobile;
    final fromLeft = _isMobile;
    final screenSize = MediaQuery.sizeOf(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final edgeInset = fromLeft ? mediaPadding.left : mediaPadding.right;
    final panelWidth = computeFullscreenFollowLayout(
      screenSize,
      mediaPadding,
      isMobile: isMobile,
    ).panelWidth;
    const borderRadius = 16.0;
    final panelRadius = BorderRadius.only(
      topLeft: fromLeft ? Radius.zero : const Radius.circular(borderRadius),
      bottomLeft: fromLeft ? Radius.zero : const Radius.circular(borderRadius),
      topRight: fromLeft ? const Radius.circular(borderRadius) : Radius.zero,
      bottomRight:
          fromLeft ? const Radius.circular(borderRadius) : Radius.zero,
    );

    const edgeShadowWidth = 18.0;
    // 滑入行程：面板本身 + 外侧渐变阴影条，与 SlideTransition 的 ±100% 一致。
    final slideTravel = panelWidth + edgeInset + edgeShadowWidth;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

    final shadowTex = _GlassGradientCache.shadowImage(
      isDark: isDark,
      fromLeft: fromLeft,
      onReady: _onTextureReady,
    );
    final edgeShadow = IgnorePointer(
      child: SizedBox(
        width: 18,
        child: shadowTex != null
            ? RawImage(
                image: shadowTex,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.low,
              )
            : const SizedBox.shrink(),
      ),
    );

    final (baseStart, baseEnd, sheenStart, sheenEnd) =
        _panelGradientColors(theme);
    final panelTex = _GlassGradientCache.panelImage(
      isDark: isDark,
      fromLeft: fromLeft,
      baseStart: baseStart,
      baseEnd: baseEnd,
      sheenStart: sheenStart,
      sheenEnd: sheenEnd,
      onReady: _onTextureReady,
    );
    final glassPanel = ClipRRect(
      borderRadius: panelRadius,
      child: SizedBox(
        width: panelWidth + edgeInset,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: panelTex != null
                    ? RawImage(
                        image: panelTex,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.low,
                      )
                    : ColoredBox(
                        color: Color.lerp(baseStart, baseEnd, 0.5)!,
                      ),
              ),
            ),
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(
                  color: isDark
                      ? Colors.white.withAlpha(46)
                      : AppColors.lightDivider,
                  width: 0.9,
                ),
                borderRadius: panelRadius,
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  left: fromLeft ? edgeInset : 0,
                  right: fromLeft ? 0 : edgeInset,
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: SafeArea(
                    left: false,
                    right: false,
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      removeBottom: true,
                      removeLeft: true,
                      removeRight: true,
                      child: _panel,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Positioned.fill(
      child: Offstage(
        offstage: !_visible,
        child: IgnorePointer(
          ignoring: !_visible,
          child: ExcludeFocus(
            excluding: !_visible,
            // 抽屉打开期间滚轮只服务抽屉：列表能滚就滚，滚不动（到顶/到底、
            // 落在标题栏或分类标签等非滚动区）也不再冒泡成音量调节。
            child: ScrollWheelShield(
              enabled: _visible,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.controller.closeFollowDrawer,
                      child: AnimatedBuilder(
                        animation: _animController,
                        builder: (_, __) {
                          final alpha =
                              (_slideAnimation.value.clamp(0.0, 1.0) * 14)
                                  .round();
                          return ColoredBox(
                            color: Color.fromARGB(alpha, 0, 0, 0),
                          );
                        },
                      ),
                    ),
                  ),
                  Align(
                    alignment:
                        fromLeft ? Alignment.topLeft : Alignment.topRight,
                    // 设备像素级滑入：面板子树只构建一次，逐帧只更新位移，
                    // 文字不会因为分数位移反复换栅格相位。
                    child: AnimatedBuilder(
                      animation: _animController,
                      builder: (_, child) {
                        final dx = fullscreenFollowSlideOffset(
                          progress: _slideAnimation.value,
                          travel: slideTravel,
                          devicePixelRatio: devicePixelRatio,
                        );
                        return Transform.translate(
                          offset: Offset(fromLeft ? -dx : dx, 0),
                          child: child,
                        );
                      },
                      child: RepaintBoundary(
                        child: SizedBox(
                          height: screenSize.height,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: fromLeft
                                ? [glassPanel, edgeShadow]
                                : [edgeShadow, glassPanel],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
