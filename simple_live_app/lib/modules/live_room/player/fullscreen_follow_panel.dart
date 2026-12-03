import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_category_group.dart';
import 'package:simple_live_app/modules/follow_user/follow_category_name.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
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

/// 常驻抽屉的轻量复位句柄：清搜索、清分类并回顶，不触发整棵列表重建。
class FullscreenFollowPanelViewController {
  VoidCallback? _onReset;

  void _attach(VoidCallback callback) => _onReset = callback;

  void _detach(VoidCallback callback) {
    if (identical(_onReset, callback)) _onReset = null;
  }

  /// 列表尚未挂载时为空操作。
  void reset() => _onReset?.call();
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

  @override
  void initState() {
    super.initState();
    widget.viewController?._attach(_resetView);
  }

  @override
  void didUpdateWidget(covariant FullscreenFollowPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewController, widget.viewController)) {
      oldWidget.viewController?._detach(_resetView);
      widget.viewController?._attach(_resetView);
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
    if (_scrollController.hasClients && _scrollController.offset != 0) {
      _scrollController.jumpTo(0);
    }
  }

  @override
  void dispose() {
    widget.viewController?._detach(_resetView);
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
  ) {
    if (_selectedFilterId == '1') {
      return service.liveList.toList();
    }
    final tag = tags.firstWhereOrNull((t) => t.id == _selectedFilterId);
    if (tag == null) {
      return service.liveList.toList();
    }
    return service.followList
        .where((user) => tag.userId.contains(user.id))
        .toList();
  }

  Color _glassDividerColor(BuildContext context, {bool section = false}) {
    final theme = Theme.of(context);
    if (!widget.glassSurface) {
      return section
          ? theme.dividerColor.withAlpha(32)
          : Colors.grey.withAlpha(25);
    }
    final isDark = theme.brightness == Brightness.dark;
    return isDark ? Colors.white.withAlpha(28) : Colors.black.withAlpha(22);
  }

  TextStyle _applyGlassHeadingStyle(BuildContext context, TextStyle? base) {
    if (!widget.glassSurface) return base ?? const TextStyle();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolved = base ?? const TextStyle();
    if (!isDark) {
      return resolved.copyWith(color: const Color(0xFF111827));
    }
    return resolved.copyWith(
      color: Colors.white.withAlpha(248),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final layout = computeFullscreenFollowLayout(
      media.size,
      media.padding,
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
        ? (isDark ? Colors.white.withAlpha(22) : Colors.white.withAlpha(140))
        : colorScheme.surfaceContainerHighest.withAlpha(70);
    final rimColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(40) : Colors.black.withAlpha(24))
        : theme.dividerColor.withAlpha(30);
    final hintColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(165) : Colors.black.withAlpha(135))
        : Colors.grey;
    final iconColor = widget.glassSurface
        ? (isDark ? Colors.white.withAlpha(185) : Colors.black.withAlpha(145))
        : null;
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
        },
      ),
    );
  }

  Widget _buildRefreshButton({double size = 18, Color? color}) {
    return Obx(() {
      final updating = FollowService.instance.updating.value;
      if (updating) {
        return SizedBox(
          width: 36,
          height: 36,
          child: Center(
            child: SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      return IconButton(
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        onPressed: () => FollowService.instance.loadData(),
        icon: Icon(Icons.refresh, size: size, color: color),
        tooltip: '刷新关注状态',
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
                              ? colorScheme.primary.withAlpha(isDark ? 68 : 36)
                              : (isDark
                                  ? Colors.white.withAlpha(14)
                                  : Colors.white.withAlpha(95)))
                          : (selected
                              ? colorScheme.primary.withAlpha(24)
                              : null);
                      final borderColor = widget.glassSurface
                          ? (selected
                              ? colorScheme.primary.withAlpha(isDark ? 210 : 230)
                              : (isDark
                                  ? Colors.white.withAlpha(58)
                                  : Colors.black.withAlpha(48)))
                          : (selected
                              ? (theme.textTheme.bodyMedium?.color ??
                                  colorScheme.primary)
                              : Colors.grey);
                      final labelColor = widget.glassSurface
                          ? (selected
                              ? (isDark ? Colors.white : colorScheme.primary)
                              : (isDark
                                  ? Colors.white.withAlpha(200)
                                  : Colors.black.withAlpha(165)))
                          : (selected
                              ? theme.textTheme.bodyMedium?.color
                              : Colors.grey);
                      return InkWell(
                        borderRadius: AppStyle.radius24,
                        onTap: () {
                          if (_selectedFilterId == option.id) return;
                          setState(() => _selectedFilterId = option.id);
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

    Widget buildChip({
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      final fill = widget.glassSurface
          ? (selected
              ? colorScheme.primary.withAlpha(isDark ? 76 : 40)
              : (isDark
                  ? Colors.white.withAlpha(20)
                  : Colors.white.withAlpha(115)))
          : (selected
              ? colorScheme.primary.withAlpha(32)
              : colorScheme.surfaceContainerHighest.withAlpha(55));
      final labelColor = selected
          ? (widget.glassSurface && isDark ? Colors.white : colorScheme.primary)
          : (widget.glassSurface
              ? (isDark
                  ? Colors.white.withAlpha(220)
                  : const Color(0xFF1F2937))
              : theme.textTheme.bodyMedium?.color?.withAlpha(205));
      return Material(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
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
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        layout.horizontalPadding,
        hasFilterBar ? 2 : (widget.isMobile ? 8 : 10),
        layout.horizontalPadding,
        widget.isMobile ? 4 : 6,
      ),
      child: SingleChildScrollView(
        key: const ValueKey('fs-category-filter-bar'),
        scrollDirection: Axis.horizontal,
        child: Wrap(
          spacing: widget.isMobile ? 6 : 8,
          children: [
            buildChip(
              label: '全部分类',
              selected: effectiveCategory == null,
              onTap: () {
                if (_selectedCategory == null) return;
                setState(() => _selectedCategory = null);
                if (_scrollController.hasClients) {
                  _scrollController.jumpTo(0);
                }
              },
            ),
            for (final group in groups)
              buildChip(
                label: '${group.key} ${group.value.length}',
                selected: effectiveCategory == group.key,
                onTap: () {
                  final next =
                      effectiveCategory == group.key ? null : group.key;
                  setState(() => _selectedCategory = next);
                  if (_scrollController.hasClients) {
                    _scrollController.jumpTo(0);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, FullscreenFollowLayout layout) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Obx(() {
      final service = FollowService.instance;
      final tags = _allFilterTags(service);
      final activeId =
          tags.any((t) => t.id == _selectedFilterId) ? _selectedFilterId : '1';
      final statusUsers = _filteredUsers(service, tags)
          .where((u) => Sites.allSites.containsKey(u.siteId))
          .toList();
      final siteOrder = Get.isRegistered<AppSettingsController>()
          ? AppSettingsController.instance.siteSort.toList()
          : const <String>[];
      final allGroups = groupFollowUsersByCategory(statusUsers);
      // 用 liveList 快照计数，避免逐个读取 liveStatus 把整棵列表挂到每个主播的
      // 状态流上；状态刷新只在本快照更新时合并重建一次。
      final liveIds = <String>{
        for (final user in service.liveList) user.id,
      };
      Map<String, int> liveCountsOf(Map<String, List<FollowUser>> groups) => {
            for (final entry in groups.entries)
              entry.key:
                  entry.value.where((user) => liveIds.contains(user.id)).length,
          };
      final allSortedGroups = sortFollowCategoryGroups(
        allGroups,
        previousOrder: _categoryOrder,
        liveCounts: liveCountsOf(allGroups),
      );
      final effectiveCategory = _selectedCategory != null &&
              allGroups.containsKey(_selectedCategory)
          ? _selectedCategory
          : null;
      final query = _searchQuery.trim().toLowerCase();
      final visibleUsers = (effectiveCategory == null && query.isEmpty)
          ? statusUsers
          : statusUsers.where((user) {
              final category = normalizeFollowCategory(user.categoryName);
              if (effectiveCategory != null && category != effectiveCategory) {
                return false;
              }
              if (query.isEmpty) return true;
              final siteName =
                  Sites.allSites[user.siteId]?.name.toLowerCase() ?? '';
              return user.userName.toLowerCase().contains(query) ||
                  category.toLowerCase().contains(query) ||
                  siteName.contains(query);
            }).toList();
      final visibleGroups = groupFollowUsersByCategory(visibleUsers);
      final sortedGroups = (effectiveCategory == null && query.isEmpty)
          ? allSortedGroups
          : sortFollowCategoryGroups(
              visibleGroups,
              previousOrder: List<String>.of(_categoryOrder),
              liveCounts: liveCountsOf(visibleGroups),
            );
      final sortedMembers = [
        for (final g in sortedGroups)
          sortFollowCategoryMembers(g.value, siteOrder),
      ];
      final activeSiteId = widget.controller.rxSite.value.id;
      final activeRoomId = widget.controller.rxRoomId.value;
      final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
      final effectiveCardHeight =
          (layout.cardHeight * (1 + (textScale - 1) * 0.65)).ceilToDouble();
      final cardStyle = layout.compactStyle.copyWith(
        showStatusText: activeId != '1',
        glassSurface: widget.glassSurface,
      );

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (allSortedGroups.length >= 2)
            _buildCategoryBar(
              context,
              layout,
              allSortedGroups,
              effectiveCategory,
              hasFilterBar: tags.length > 1 || !widget.showHeader,
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: service.loadData,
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
                    return CustomScrollView(
                      controller: _scrollController,
                      cacheExtent: widget.listCacheExtent,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        if (sortedGroups.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: (query.isNotEmpty ||
                                    effectiveCategory != null)
                                ? _buildFilteredEmptyState(context)
                                : _buildEmptyState(context, service, activeId),
                          )
                        else
                          for (var i = 0; i < sortedGroups.length; i++) ...[
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                layout.horizontalPadding,
                                i == 0
                                    ? (widget.isMobile ? 6 : 10)
                                    : layout.sectionSpacing,
                                layout.horizontalPadding,
                                widget.isMobile ? 6 : 10,
                              ),
                              sliver: SliverToBoxAdapter(
                                key: ValueKey('fs-group-${sortedGroups[i].key}'),
                                child: Row(
                                  children: [
                                    Container(
                                      width: widget.isMobile ? 3 : 3.5,
                                      height: widget.isMobile ? 13 : 16,
                                      decoration: BoxDecoration(
                                        color: colorScheme.primary,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${sortedGroups[i].key} ${sortedGroups[i].value.length}人',
                                      style: _applyGlassHeadingStyle(
                                        context,
                                        TextStyle(
                                          fontSize: layout.groupTitleFontSize,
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
                              ),
                            ),
                            SliverPadding(
                              padding: EdgeInsets.symmetric(
                                horizontal: layout.horizontalPadding,
                              ),
                              sliver: SliverGrid.builder(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: cols,
                                  mainAxisSpacing: layout.rowSpacing,
                                  crossAxisSpacing: layout.itemSpacing,
                                  mainAxisExtent: effectiveCardHeight,
                                ),
                                itemCount: sortedMembers[i].length,
                                itemBuilder: (_, index) {
                                  final item = sortedMembers[i][index];
                                  return FollowUserItem(
                                    key: ValueKey('fs-item-${item.id}'),
                                    item: item,
                                    compactStyle: cardStyle,
                                    playing: activeSiteId == item.siteId &&
                                        activeRoomId == item.roomId,
                                    onTap: () {
                                      final site = Sites.allSites[item.siteId];
                                      if (site == null) return;
                                      widget.onSelectRoom(site, item.roomId);
                                    },
                                  );
                                },
                              ),
                            ),
                          ],
                        const SliverToBoxAdapter(child: SizedBox(height: 16)),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      );
    });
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
                    color: widget.glassSurface
                        ? (isDark
                            ? Colors.white.withAlpha(210)
                            : Colors.black.withAlpha(170))
                        : Colors.grey,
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
                    color: widget.glassSurface
                        ? (isDark
                            ? Colors.white.withAlpha(210)
                            : Colors.black.withAlpha(170))
                        : Colors.grey,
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
  late final AnimationController _animController;
  late final FullscreenFollowPanelViewController _panelViewController;
  late final bool _isMobile;
  late Widget _panel;
  late Worker _openWorker;
  Timer? _prewarmTimer;
  bool _mounted = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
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
      _animController.value = 1.0;
    } else if (Get.isRegistered<FollowService>()) {
      _prewarmTimer = Timer(
        const Duration(milliseconds: 1200),
        _runIdlePrewarm,
      );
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
        FollowService.instance.liveList.map((u) => u.face),
        limit: 24,
      ),
    );
    // 先挂载离屏面板，首次打开只做位移，不再冷建整棵列表。
    if (!_mounted) {
      setState(() => _mounted = true);
    }
  }

  void _onOpenChanged(bool open) {
    if (!mounted) return;
    if (open) {
      _prewarmTimer?.cancel();
      if (_visible) {
        if (_animController.status != AnimationStatus.forward &&
            _animController.status != AnimationStatus.completed) {
          // 缩回途中再次打开：保持“每次打开都是初始视图”的既有行为。
          _panelViewController.reset();
          _animController.forward();
        }
        return;
      }
      setState(() {
        _mounted = true;
        _visible = true;
      });
      _animController.forward(from: 0);
    } else {
      if (!_visible) return;
      FocusManager.instance.primaryFocus?.unfocus();
      _animController.reverse();
    }
  }

  void _onAnimStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed && _visible) {
      setState(() => _visible = false);
      _panelViewController.reset();
    }
  }

  @override
  void dispose() {
    _prewarmTimer?.cancel();
    _openWorker.dispose();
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

    final edgeShadow = IgnorePointer(
      child: SizedBox(
        width: 18,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: fromLeft ? Alignment.centerLeft : Alignment.centerRight,
              end: fromLeft ? Alignment.centerRight : Alignment.centerLeft,
              colors: [
                Colors.black.withAlpha(isDark ? 68 : 26),
                Colors.transparent,
              ],
            ),
          ),
        ),
      ),
    );

    final glassPanel = ClipRRect(
      borderRadius: panelRadius,
      child: SizedBox(
        width: panelWidth + edgeInset,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: fromLeft ? Alignment.centerRight : Alignment.centerLeft,
              end: fromLeft ? Alignment.centerLeft : Alignment.centerRight,
              colors: isDark
                  ? const [
                      Color.fromARGB(166, 15, 20, 29),
                      Color.fromARGB(202, 10, 14, 22),
                    ]
                  : const [
                      Color.fromARGB(206, 248, 250, 254),
                      Color.fromARGB(228, 240, 244, 250),
                    ],
            ),
            borderRadius: panelRadius,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [
                        Colors.white.withAlpha(18),
                        Colors.transparent,
                        Colors.white.withAlpha(6),
                      ]
                    : [
                        Colors.white.withAlpha(90),
                        Colors.transparent,
                        Colors.white.withAlpha(30),
                      ],
                stops: const [0.0, 0.36, 1.0],
              ),
              borderRadius: panelRadius,
            ),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(
                  color: isDark
                      ? Colors.white.withAlpha(46)
                      : Colors.white.withAlpha(170),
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
          ),
        ),
      ),
    );

    return Positioned.fill(
      child: Offstage(
        offstage: !_visible,
        child: TickerMode(
          enabled: _visible,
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
                        child: FadeTransition(
                          opacity: _animController,
                          child: ColoredBox(
                            color: Colors.black.withAlpha(14),
                          ),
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
                          final progress = Curves.easeOutCubic
                              .transform(_animController.value);
                          final dx = fullscreenFollowSlideOffset(
                            progress: progress,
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
      ),
    );
  }
}
