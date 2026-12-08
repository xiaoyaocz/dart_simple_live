import 'package:simple_live_app/widgets/danmaku/models/danmaku_content_item.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_item.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_option.dart';
import 'package:flutter/material.dart';

class DanmakuController<T> {
  final ValueChanged<DanmakuContentItem<T>> addDanmaku;
  final ValueChanged<DanmakuOption> updateOption;
  final VoidCallback pause;
  final VoidCallback resume;
  final VoidCallback clear;

  /// 重新同步画布：重新登记控制器、回收视口外的残留弹幕、必要时重启绘制。
  ///
  /// 全屏 ↔ 窗口切换后外层布局会整块重建，房间如果还握着旧引用就会把弹幕
  /// 送进一块不再绘制的画布。调用它即可以最小的代价把房间重新挂到当前画布。
  final VoidCallback resync;
  final DanmakuOption Function() getOption;
  final bool Function() isRunning;
  final Iterable<DanmakuItem<T>> Function(Offset) findDanmaku;
  final DanmakuItem<T>? Function(Offset) findSingleDanmaku;
  final double Function() getViewWidth;
  final double Function() getViewHeight;
  final int Function()? getInFlightRasterCount;
  final int Function()? getPendingQueueLength;
  final int Function()? getOverBudgetFrameCount;

  final List<DanmakuItem<T>> scrollDanmaku;
  final List<DanmakuItem<T>> staticDanmaku;
  final List<DanmakuItem<T>> specialDanmaku;

  DanmakuOption get option => getOption();

  bool get running => isRunning();

  double get viewWidth => getViewWidth();

  double get viewHeight => getViewHeight();

  int get inFlightRasterCount => getInFlightRasterCount?.call() ?? 0;

  int get pendingQueueLength => getPendingQueueLength?.call() ?? 0;

  int get overBudgetFrameCount => getOverBudgetFrameCount?.call() ?? 0;

  DanmakuController({
    required this.addDanmaku,
    required this.updateOption,
    required this.pause,
    required this.resume,
    required this.clear,
    required this.resync,
    required this.getOption,
    required this.isRunning,
    required this.findDanmaku,
    required this.findSingleDanmaku,
    required this.getViewWidth,
    required this.getViewHeight,
    required this.scrollDanmaku,
    required this.staticDanmaku,
    required this.specialDanmaku,
    this.getInFlightRasterCount,
    this.getPendingQueueLength,
    this.getOverBudgetFrameCount,
  });
}
