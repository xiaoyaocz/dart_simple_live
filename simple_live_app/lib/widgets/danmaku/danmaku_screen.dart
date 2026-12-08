import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:simple_live_app/widgets/danmaku/danmaku_controller.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_content_item.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_item.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_option.dart';
import 'package:simple_live_app/widgets/danmaku/scroll_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/special_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/static_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class DanmakuScreen<T> extends StatefulWidget {
  // 创建Screen后返回控制器
  final ValueChanged<DanmakuController<T>> createdController;
  final DanmakuOption option;

  const DanmakuScreen({
    required this.createdController,
    required this.option,
    super.key,
  });

  @override
  State<DanmakuScreen<T>> createState() => _DanmakuScreenState<T>();
}

class _DanmakuScreenState<T> extends State<DanmakuScreen<T>>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<int> _imageChanges = ValueNotifier(0);
  bool _imagePaintQueued = false;
  void _requestImagePaint() {
    if (_imagePaintQueued || !mounted) return;
    _imagePaintQueued = true;
    // Cached providers may complete synchronously during paint. Notify only
    // after this frame, and coalesce duplicate listeners for identical emojis.
    scheduleMicrotask(() {
      _imagePaintQueued = false;
      if (mounted) _imageChanges.value++;
    });
  }

  /// 视图宽度
  double _viewWidth = 0;
  double _viewHeight = 0;
  double devicePixelRatio = 1;

  /// 弹幕配置
  late final ValueNotifier<DanmakuOption> _optionNotifier;
  DanmakuOption get _option => _optionNotifier.value;

  /// 滚动弹幕
  final _scrollDanmakuItems = <DanmakuItem<T>>[];

  /// 静态弹幕
  final _staticDanmakuItems = ListValueNotifier(<DanmakuItem<T>>[]);

  /// 高级弹幕
  final _specialDanmakuItems = <DanmakuItem<T>>[];

  /// 弹幕高度
  late double _danmakuHeight;

  /// 弹幕轨道数
  int _trackCount = 0;

  /// 弹幕轨道位置
  ///
  /// 首帧布局前为空数组：此时收到的弹幕宁可先拒绝，也不要在访问 `late`
  /// 字段时抛错把整条消息回调打断。
  List<double> _trackYPositions = const [];

  /// 画布最后一次登记的控制器，用于全屏/窗口切换后重新挂回房间。
  late final DanmakuController<T> _controller;

  late final _random = Random();

  late final Ticker _ticker;
  late final ValueNotifier<int> _tickNotifier;
  late final ValueNotifier<int> _specialTickNotifier;
  late final ValueNotifier<double> _opacityNotifier;
  late int _lastTick = 0;

  /// 运行状态
  bool _running = true;
  bool _tickerModeEnabled = true;
  static const int maxInFlightRasters = 4;
  static const int frameLayoutBudgetUs = 2000;
  static const int maxPendingQueueSize = 256;
  static const int minTickIntervalUs = 15000;

  int _frameLayoutElapsedUs = 0;
  int _frameNewItems = 0;
  bool _frameBudgetResetScheduled = false;
  bool _overBudgetCountedThisFrame = false;
  int _overBudgetFrameCount = 0;
  int _inFlightRasters = 0;
  int _rasterEpoch = 0;
  int _lastPublishedTickUs = -minTickIntervalUs;
  final Queue<DanmakuContentItem<T>> _pendingIdleQueue =
      Queue<DanmakuContentItem<T>>();
  final Queue<({DanmakuPictureRecord record, DanmakuItem<T> item, int epoch})>
      _pendingPictureJobs =
      Queue<({DanmakuPictureRecord record, DanmakuItem<T> item, int epoch})>();
  Timer? _idleDrainTimer;

  int get _activeItemCount =>
      _scrollDanmakuItems.length +
      _staticDanmakuItems.value.length +
      _specialDanmakuItems.length;

  void _startTicker() {
    if (!_ticker.isActive) {
      _lastPublishedTickUs = -minTickIntervalUs;
      _ticker.start();
    }
  }

  void _stopTicker() {
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _lastPublishedTickUs = -minTickIntervalUs;
  }

  void _scheduleFrameBudgetReset() {
    if (_frameBudgetResetScheduled) return;
    _frameBudgetResetScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _frameBudgetResetScheduled = false;
      _frameLayoutElapsedUs = 0;
      _frameNewItems = 0;
      _overBudgetCountedThisFrame = false;
      if (mounted &&
          _pendingIdleQueue.isNotEmpty &&
          _inFlightRasters < maxInFlightRasters) {
        _scheduleIdleDrain();
      }
    });
  }

  void _scheduleIdleDrain() {
    if (!mounted || _pendingIdleQueue.isEmpty || _idleDrainTimer != null) return;
    _idleDrainTimer = Timer(Duration.zero, () {
      _idleDrainTimer = null;
      if (!mounted || _pendingIdleQueue.isEmpty) return;
      // Use Priority.animation while ticker runs so defaultSchedulingStrategy
      // does not starve deferred bullets behind active animation callbacks.
      SchedulerBinding.instance.scheduleTask<void>(
        _drainPendingQueue,
        _running ? Priority.animation : Priority.idle,
      );
    });
  }

  void _drainPendingQueue() {
    if (!mounted) return;
    while (_pendingIdleQueue.isNotEmpty &&
        _inFlightRasters < maxInFlightRasters &&
        _frameLayoutElapsedUs < frameLayoutBudgetUs) {
      if (_activeItemCount >= 1000) {
        _pendingIdleQueue.clear();
        break;
      }
      final next = _pendingIdleQueue.removeFirst();
      _addDanmaku(next);
    }
  }

  void _discardPendingRasterWork() {
    _rasterEpoch++;
    _idleDrainTimer?.cancel();
    _idleDrainTimer = null;
    _pendingIdleQueue.clear();
    while (_pendingPictureJobs.isNotEmpty) {
      final job = _pendingPictureJobs.removeFirst();
      job.record.picture.dispose();
    }
  }

  void _enqueuePictureJob(
    DanmakuPictureRecord record,
    DanmakuItem<T> item,
  ) {
    final epoch = _rasterEpoch;
    if (_inFlightRasters < maxInFlightRasters) {
      _startPictureJob(record, item, epoch);
    } else {
      _pendingPictureJobs.add((record: record, item: item, epoch: epoch));
    }
  }

  void _startPictureJob(
    DanmakuPictureRecord record,
    DanmakuItem<T> item,
    int epoch,
  ) {
    _inFlightRasters++;
    DmUtils.rasterizePictureAsync(record).then((img) {
      if (!mounted || epoch != _rasterEpoch || item.isDisposed) {
        img.dispose();
        return;
      }
      item.attachImage(img);
    }).catchError((Object _) {
      // Keep placeholder skipped cleanly without failing paint.
    }).whenComplete(() {
      if (_inFlightRasters > 0) _inFlightRasters--;
      if (!mounted) return;
      while (_inFlightRasters < maxInFlightRasters &&
          _pendingPictureJobs.isNotEmpty) {
        final nextJob = _pendingPictureJobs.removeFirst();
        if (nextJob.epoch != _rasterEpoch || nextJob.item.isDisposed) {
          nextJob.record.picture.dispose();
          continue;
        }
        _startPictureJob(nextJob.record, nextJob.item, nextJob.epoch);
      }
      if (_pendingIdleQueue.isNotEmpty &&
          _inFlightRasters < maxInFlightRasters &&
          _frameLayoutElapsedUs < frameLayoutBudgetUs) {
        _scheduleIdleDrain();
      }
    });
  }

  void _rebuildItemRaster(DanmakuItem<T> item, {bool forceSync = false}) {
    final content = item.content;
    if (!forceSync && !content.selfSend) {
      final cached = DmUtils.takeCachedDanmakuImage(
        content: content,
        fontSize: _option.fontSize,
        fontWeight: _option.fontWeight,
        strokeWidth: _option.strokeWidth,
        devicePixelRatio: devicePixelRatio,
        fontFamily: _option.fontFamily,
      );
      if (cached != null) {
        item.width = cached.width;
        item.height = cached.height;
        item.attachImage(cached.image);
        return;
      }
    }

    final paragraph = DmUtils.generateParagraph(
      content: content,
      fontSize: _option.fontSize,
      fontWeight: _option.fontWeight,
      fontFamily: _option.fontFamily,
    );
    try {
      item.width = (content.selfSend
              ? paragraph.maxIntrinsicWidth + 4
              : paragraph.maxIntrinsicWidth) +
          _option.strokeWidth;
      item.height = paragraph.height + _option.strokeWidth;
      item.initializeInlineImages(
        paragraph,
        _option.fontSize,
        _option.strokeWidth,
      );
      if (forceSync || content.selfSend) {
        final raster = DmUtils.acquireDanmakuImage(
          contentParagraph: paragraph,
          content: content,
          fontSize: _option.fontSize,
          fontWeight: _option.fontWeight,
          strokeWidth: _option.strokeWidth,
          devicePixelRatio: devicePixelRatio,
          fontFamily: _option.fontFamily,
        );
        item.attachImage(raster.image);
      } else {
        final record = DmUtils.recordDanmakuPicture(
          contentParagraph: paragraph,
          content: content,
          fontSize: _option.fontSize,
          fontWeight: _option.fontWeight,
          strokeWidth: _option.strokeWidth,
          devicePixelRatio: devicePixelRatio,
          fontFamily: _option.fontFamily,
        );
        _enqueuePictureJob(record, item);
      }
    } finally {
      paragraph.dispose();
    }
  }

  @override
  void initState() {
    super.initState();
    _optionNotifier = ValueNotifier(widget.option);
    DmUtils.updateSelfSendPaint(_option.strokeWidth);

    _danmakuHeight = _textPainter.height;

    _ticker = createTicker(_tick);
    _tickNotifier = ValueNotifier(0);
    _specialTickNotifier = ValueNotifier(0);
    _opacityNotifier = ValueNotifier(_option.opacity);
    _optionNotifier.addListener(_syncOpacity);

    _controller = DanmakuController<T>(
      addDanmaku: _addDanmaku,
      updateOption: _updateOption,
      pause: _pause,
      resume: _resume,
      clear: _clear,
      resync: _resync,
      getOption: () => _option,
      isRunning: () => _running,
      findDanmaku: findDanmaku,
      findSingleDanmaku: findSingleDanmaku,
      getViewWidth: () => _viewWidth,
      getViewHeight: () => _viewHeight,
      getInFlightRasterCount: () => _inFlightRasters,
      getPendingQueueLength: () => _pendingIdleQueue.length,
      getOverBudgetFrameCount: () => _overBudgetFrameCount,
      scrollDanmaku: _scrollDanmakuItems,
      staticDanmaku: _staticDanmakuItems.value,
      specialDanmaku: _specialDanmakuItems,
    );
    widget.createdController(_controller);
  }

  @override
  void activate() {
    super.activate();
    // 全屏、退出全屏、恢复窗口都会重建播放器外层布局，画布元素可能整块搬到
    // 另一棵子树里。搬动后房间若还握着旧的控制器，新弹幕就会送进一块不再
    // 绘制的画布；每次重新激活都登记一次，保证房间指向当前这块画布。
    widget.createdController(_controller);
    if (_running && _hasItems && !_ticker.isActive) {
      _startTicker();
    }
    // `activate` 处在构建阶段，此刻直接通知监听者会命中「build 期间
    // markNeedsBuild」；搬到当前帧结束之后再补一次重绘。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _repaintNow();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerModeEnabled = TickerMode.valuesOf(context).enabled;
    _setImagesActive(_running && _tickerModeEnabled);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    if (devicePixelRatio != this.devicePixelRatio) {
      this.devicePixelRatio = devicePixelRatio;
      _discardPendingRasterWork();
      DmUtils.clearImageCache();
      for (var item in _scrollDanmakuItems) {
        item.clearRaster();
        _rebuildItemRaster(item, forceSync: item.content.selfSend);
      }
      for (var item in _staticDanmakuItems.value) {
        item.clearRaster();
        _rebuildItemRaster(item, forceSync: item.content.selfSend);
      }
      for (var item in _specialDanmakuItems) {
        item.clearRaster();
      }
    }
  }

  int _time = 0;
  void _tick(Duration elapsed) {
    final elapsedUs = elapsed.inMicroseconds;
    if (elapsedUs >= _lastPublishedTickUs &&
        elapsedUs - _lastPublishedTickUs < minTickIntervalUs) {
      return;
    }
    _lastPublishedTickUs = elapsedUs;
    final currentTick = elapsed.inMilliseconds + _lastTick;
    _tickNotifier.value = currentTick;
    if (_specialDanmakuItems.isNotEmpty) {
      _specialTickNotifier.value = currentTick;
    }
    if (_time++ > 10) {
      _time = 0;
      _lazyTick(currentTick);
    }
  }

  TextPainter get _textPainter => TextPainter(
        text: TextSpan(
          text: '弹幕',
          style: TextStyle(
            fontSize: _option.fontSize,
            height: _option.lineHeight,
            fontFamily: _option.fontFamily,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void dispose() {
    _running = false;
    _ticker.dispose();
    _clearDanmakus();
    _imageChanges.dispose();
    _tickNotifier.dispose();
    _specialTickNotifier.dispose();
    _optionNotifier.removeListener(_syncOpacity);
    _opacityNotifier.dispose();
    _optionNotifier.dispose();
    _staticDanmakuItems.dispose();
    super.dispose();
  }

  void _handleAddDanmaku(
    DanmakuContentItem<T> content,
    bool Function(double, double) canAdd,
  ) {
    // 退出全屏后外层布局会先重建、再收到房间推来的弹幕：这一拍如果轨道表还是
    // 空的（首帧前或尺寸刚变过），弹幕会因为「没有轨道可放」被静默丢掉。
    _ensureTracks();

    // 1) Cache hit bypasses layout/raster budget & in-flight limits.
    final cached = DmUtils.takeCachedDanmakuImage(
      content: content,
      fontSize: _option.fontSize,
      fontWeight: _option.fontWeight,
      strokeWidth: _option.strokeWidth,
      devicePixelRatio: devicePixelRatio,
      fontFamily: _option.fontFamily,
    );

    if (cached != null) {
      bool addedCached = false;
      DanmakuItem<T> buildCachedItem(double yPos) => DanmakuItem<T>(
            onImageChanged: _requestImagePaint,
            onRasterInvalidated: (it) =>
                _rebuildItemRaster(it, forceSync: it.content.selfSend),
            fontFamily: _option.fontFamily,
            yPosition: yPos,
            xPosition: _viewWidth,
            width: cached.width,
            height: cached.height,
            content: content,
            image: cached.image,
          )..setImagesActive(_running && _tickerModeEnabled);

      for (var i = 0; i < _trackYPositions.length; i++) {
        final yPosition = _trackYPositions[i];
        if (addedCached = canAdd(yPosition, cached.width)) {
          final item = buildCachedItem(yPosition);
          if (content.type == DanmakuItemType.scroll) {
            _scrollDanmakuItems.add(item);
          } else if (_running) {
            _staticDanmakuItems.add(item);
          } else {
            _staticDanmakuItems.value.add(item);
          }
          break;
        }
        if (content.type == DanmakuItemType.scroll &&
            i == _trackYPositions.length - 1 &&
            _option.massiveMode) {
          addedCached = true;
          _scrollDanmakuItems.add(buildCachedItem(
            _trackYPositions[_random.nextInt(_trackYPositions.length)],
          ));
          break;
        }
      }
      if (!addedCached) {
        cached.image.dispose();
      } else if (_running && !_ticker.isActive) {
        _startTicker();
      }
      return;
    }

    // 2) Normal items obey 2ms per-frame layout budget and max 4 in-flight async rasters.
    if (!_option.massiveMode &&
        !content.selfSend &&
        (_inFlightRasters >= maxInFlightRasters ||
            (_frameNewItems >= 2 &&
                _frameLayoutElapsedUs >= frameLayoutBudgetUs))) {
      if (!_overBudgetCountedThisFrame) {
        _overBudgetCountedThisFrame = true;
        _overBudgetFrameCount++;
      }
      _scheduleFrameBudgetReset();
      if (_pendingIdleQueue.length < maxPendingQueueSize) {
        _pendingIdleQueue.addLast(content);
        if (_inFlightRasters < maxInFlightRasters &&
            _frameLayoutElapsedUs < frameLayoutBudgetUs) {
          _scheduleIdleDrain();
        }
      }
      return;
    }

    if (!content.selfSend) {
      _frameNewItems++;
    }
    final frameWatch = Stopwatch()..start();
    bool added = false;
    final paragraph = DmUtils.generateParagraph(
      content: content,
      fontSize: _option.fontSize,
      fontWeight: _option.fontWeight,
      fontFamily: _option.fontFamily,
    );

    try {
      final danmakuWidth = (content.selfSend
              ? paragraph.maxIntrinsicWidth + 4
              : paragraph.maxIntrinsicWidth) +
          _option.strokeWidth;
      final danmakuHeight = paragraph.height + _option.strokeWidth;

      DanmakuItem<T> buildAdmittedItem(double yPos) {
        if (content.selfSend) {
          final raster = DmUtils.acquireDanmakuImage(
            contentParagraph: paragraph,
            content: content,
            fontSize: _option.fontSize,
            fontWeight: _option.fontWeight,
            strokeWidth: _option.strokeWidth,
            devicePixelRatio: devicePixelRatio,
            fontFamily: _option.fontFamily,
          );
          return DanmakuItem<T>(
            onImageChanged: _requestImagePaint,
            onRasterInvalidated: (it) =>
                _rebuildItemRaster(it, forceSync: it.content.selfSend),
            fontFamily: _option.fontFamily,
            yPosition: yPos,
            xPosition: _viewWidth,
            width: danmakuWidth,
            height: danmakuHeight,
            content: content,
            image: raster.image,
          )
            ..setImagesActive(_running && _tickerModeEnabled)
            ..initializeInlineImages(
              paragraph,
              _option.fontSize,
              _option.strokeWidth,
            );
        }

        final item = DanmakuItem<T>(
          onImageChanged: _requestImagePaint,
          onRasterInvalidated: (it) =>
              _rebuildItemRaster(it, forceSync: it.content.selfSend),
          fontFamily: _option.fontFamily,
          yPosition: yPos,
          xPosition: _viewWidth,
          width: danmakuWidth,
          height: danmakuHeight,
          content: content,
          image: null,
        )
          ..setImagesActive(_running && _tickerModeEnabled)
          ..initializeInlineImages(
            paragraph,
            _option.fontSize,
            _option.strokeWidth,
          );
        final record = DmUtils.recordDanmakuPicture(
          contentParagraph: paragraph,
          content: content,
          fontSize: _option.fontSize,
          fontWeight: _option.fontWeight,
          strokeWidth: _option.strokeWidth,
          devicePixelRatio: devicePixelRatio,
          fontFamily: _option.fontFamily,
        );
        _enqueuePictureJob(record, item);
        return item;
      }

      for (var i = 0; i < _trackYPositions.length; i++) {
        final yPosition = _trackYPositions[i];

        if (added = canAdd(yPosition, danmakuWidth)) {
          final item = buildAdmittedItem(yPosition);
          if (content.type == DanmakuItemType.scroll) {
            _scrollDanmakuItems.add(item);
          } else {
            if (_running) {
              _staticDanmakuItems.add(item);
            } else {
              _staticDanmakuItems.value.add(item);
            }
          }
          break;
        }

        if (content.type == DanmakuItemType.scroll &&
            i == _trackYPositions.length - 1) {
          if (content.selfSend) {
            added = true;
            _scrollDanmakuItems.add(buildAdmittedItem(_trackYPositions[0]));
            break;
          }

          if (_option.massiveMode) {
            added = true;
            _scrollDanmakuItems.add(buildAdmittedItem(
              _trackYPositions[_random.nextInt(_trackYPositions.length)],
            ));
            break;
          }
        }
      }
    } finally {
      paragraph.dispose();
    }

    frameWatch.stop();
    if (!content.selfSend) {
      _frameLayoutElapsedUs += frameWatch.elapsedMicroseconds;
      _scheduleFrameBudgetReset();
    }

    if (_running && added) {
      _startTicker();
    }
  }

  /// 添加弹幕
  void _addDanmaku(DanmakuContentItem<T> content) {
    if (!mounted) {
      return;
    }
    // Massive mode and paused screens cannot rely on track admission/expiry
    // to bound retention. Reject excess items before layout or image allocation.
    if (_scrollDanmakuItems.length +
            _staticDanmakuItems.value.length +
            _specialDanmakuItems.length >=
        1000) {
      return;
    }

    switch (content.type) {
      case DanmakuItemType.scroll:
        if (_option.hideScroll) return;
        _handleAddDanmaku(content, _scrollCanAddToTrack);
        break;
      case DanmakuItemType.top:
        if (_option.hideTop) return;
        _handleAddDanmaku(
          content,
          (yPosition, danmakuWidth) {
            return _topCanAddToTrack(yPosition);
          },
        );
        break;
      case DanmakuItemType.bottom:
        if (_option.hideBottom) return;
        _handleAddDanmaku(
          content,
          (yPosition, danmakuWidth) {
            if (_option.safeArea && yPosition <= _danmakuHeight) {
              return false;
            }
            return _bottomCanAddToTrack(yPosition);
          },
        );
        break;
      case DanmakuItemType.special:
        if (_option.hideSpecial) return;
        _specialDanmakuItems.add(
          DanmakuItem<T>(
              width: 0,
              height: 0,
              content: content,
              image: DmUtils.recordSpecialDanmakuImg(
                content: content as SpecialDanmakuContentItem,
                fontWeight: _option.fontWeight,
                strokeWidth: _option.strokeWidth,
                devicePixelRatio: devicePixelRatio,
                fontFamily: _option.fontFamily,
              )),
        );
        if (_running) {
          _startTicker();
        }
        break;
    }
  }

  /// 暂停
  void _pause() {
    if (!mounted) return;
    _running = false;
    _setImagesActive(false);
    if (_ticker.isActive) {
      _lastTick = _tickNotifier.value;
      _stopTicker();
    }
  }

  /// 恢复
  void _resume() {
    if (!mounted) return;
    _running = true;
    _setImagesActive(_tickerModeEnabled);
    _startTicker();
    _staticDanmakuItems.refresh();
  }

  void _setImagesActive(bool active) {
    for (final item
        in _scrollDanmakuItems.followedBy(_staticDanmakuItems.value)) {
      item.setImagesActive(active);
    }
  }

  bool get _hasItems =>
      _scrollDanmakuItems.isNotEmpty ||
      _staticDanmakuItems.value.isNotEmpty ||
      _specialDanmakuItems.isNotEmpty;

  /// 立刻按当前数据重绘一层。
  ///
  /// 画布内容来自 `_tickNotifier` / `_staticDanmakuItems`，清空或换尺寸后如果
  /// 不主动通知，屏幕上会一直留着上一帧的旧弹幕。
  void _repaintNow() {
    _tickNotifier.refresh();
    _specialTickNotifier.refresh();
    _staticDanmakuItems.refresh();
  }

  /// 全屏 / 退出全屏 / 恢复窗口后的重新同步入口。
  ///
  /// 1. 重新把控制器登记给房间，避免房间仍向上一块画布投递弹幕；
  /// 2. 丢掉按旧尺寸排好、现在已经落到画布外再也画不出来的弹幕——
  ///    它们不会被绘制，却一直占着轨道，导致新弹幕始终进不来；
  /// 3. 还有弹幕在飞就把 ticker 重新拉起来，然后立刻重绘。
  void _resync() {
    if (!mounted) return;
    widget.createdController(_controller);
    _reapUnpaintable();
    if (_running && _hasItems) {
      _startTicker();
    }
    _repaintNow();
  }

  /// 回收当前视口下已经无法再绘制的弹幕。
  ///
  /// 窗口从全屏缩回窗口时，宽度会从 2K 掉到 1K 左右：按旧宽度出生的弹幕
  /// `xPosition` 已经超过新宽度，绘制时会被直接判定 `expired`，但轨道判定
  /// 仍然把它们算作占用，于是所有轨道被永久堵死。这里在尺寸变化或重新同步
  /// 时直接清掉，保证新弹幕能立刻进来。
  void _reapUnpaintable() {
    if (_viewWidth <= 0) return;
    final limit = _viewWidth + 1;
    _scrollDanmakuItems.removeWhere((item) {
      if (item.expired) {
        item.dispose();
        return true;
      }
      if (item.suspend) return false;
      if (item.xPosition > limit) {
        item.expired = true;
        item.dispose();
        return true;
      }
      return false;
    });
    _specialDanmakuItems.removeWhere((item) {
      if (!item.expired) return false;
      item.dispose();
      return true;
    });
  }

  /// 布局来之前就收到弹幕时补算一次轨道，避免轨道表为空导致弹幕被静默丢弃。
  void _ensureTracks() {
    if (_trackYPositions.isNotEmpty) return;
    if (_viewHeight <= 0 || _danmakuHeight <= 0) return;
    _calcTracks();
  }

  /// 清空弹幕
  void _clear() {
    if (!mounted) return;
    _clearDanmakus();
    if (_ticker.isActive) {
      // SchedulerBinding.instance.addPostFrameCallback(
      //   (_) => _ticker.stop(),
      // );
    } else {
      _tickNotifier.refresh();
    }
    // 清空后必须让绘制层知道数据已变：ticker 正在跑时下一帧自然会重绘，
    // 但 ticker 停着时（画布刚好空过一轮）不主动通知会一直留着旧画面。
    _repaintNow();
  }

  /// 更新弹幕设置
  void _updateOption(DanmakuOption option) {
    final lineHeightChanged = option.lineHeight != _option.lineHeight;
    if (lineHeightChanged) {
      _optionNotifier.value = option;
      _danmakuHeight = _textPainter.height;
      _calcTracks();
      return;
    }

    final fontSizeChanged = option.fontSize != _option.fontSize;
    final fontFamilyChanged = option.fontFamily != _option.fontFamily;

    final clearScroll = option.hideScroll && !_option.hideScroll;

    final clearParagraph = fontSizeChanged ||
        fontFamilyChanged ||
        option.fontWeight != _option.fontWeight ||
        option.strokeWidth != _option.strokeWidth;

    final needRestart = _ticker.isActive && clearScroll && clearParagraph;
    if (needRestart) {
      _lastTick = _tickNotifier.value;
      _stopTicker();
    }

    /// 需要隐藏弹幕时清理已有弹幕
    if (clearScroll) {
      for (var e in _scrollDanmakuItems) {
        e.dispose();
      }
      _scrollDanmakuItems.clear();
    }

    final clearTop = option.hideTop && !_option.hideTop;
    final clearBottom = option.hideBottom && !_option.hideBottom;
    final hideTopChanged = option.hideTop != _option.hideTop;
    final hideBottomChanged = option.hideBottom != _option.hideBottom;
    final hideScrollChanged = option.hideScroll != _option.hideScroll;
    final hideSpecialChanged = option.hideSpecial != _option.hideSpecial;
    final durationChanged = option.duration != _option.duration;
    final staticDurationChanged =
        option.staticDuration != _option.staticDuration;
    final massiveModeChanged = option.massiveMode != _option.massiveMode;
    if (clearTop || clearBottom) {
      _staticDanmakuItems.removeWhere((e) {
        final needRemove =
            (clearTop && e.content.type == DanmakuItemType.top) ||
                (clearBottom && e.content.type == DanmakuItemType.bottom);
        if (needRemove) {
          e.dispose();
        }
        return needRemove;
      });
    }
    if (option.hideSpecial && !_option.hideSpecial) {
      for (var e in _specialDanmakuItems) {
        e.dispose();
      }
      _specialDanmakuItems.clear();
    }

    /// 清理已经存在的 Paragraph 缓存
    if (clearParagraph) {
      _discardPendingRasterWork();
      DmUtils.updateSelfSendPaint(option.strokeWidth);
      for (var item in _scrollDanmakuItems) {
        item.fontFamily = option.fontFamily;
        item.clearRaster();
      }
      for (var item in _staticDanmakuItems.value) {
        item.fontFamily = option.fontFamily;
        item.clearRaster();
      }
      for (var item in _specialDanmakuItems) {
        item.clearRaster();
      }
    }

    final areaChanged = option.area != _option.area;
    final safeAreaChanged = option.safeArea != _option.safeArea;
    final nonOpacityOptionChanged = clearParagraph ||
        hideTopChanged ||
        hideBottomChanged ||
        hideScrollChanged ||
        hideSpecialChanged ||
        durationChanged ||
        staticDurationChanged ||
        massiveModeChanged ||
        areaChanged ||
        safeAreaChanged;
    _optionNotifier.value = option;
    if (clearParagraph) {
      for (var item in _scrollDanmakuItems) {
        _rebuildItemRaster(item, forceSync: item.content.selfSend);
      }
      for (var item in _staticDanmakuItems.value) {
        _rebuildItemRaster(item, forceSync: item.content.selfSend);
      }
    }
    if (fontSizeChanged) {
      _danmakuHeight = _textPainter.height;
    }
    if (fontSizeChanged || areaChanged || safeAreaChanged) {
      _calcTracks();
    }

    if (needRestart) {
      _startTicker();
    } else if (nonOpacityOptionChanged) {
      _tickNotifier.refresh();
      _specialTickNotifier.refresh();
      _staticDanmakuItems.refresh();
    }
  }

  void _syncOpacity() {
    final opacity = _option.opacity;
    if (opacity != _opacityNotifier.value) {
      _opacityNotifier.value = opacity;
    }
  }

  void _clearDanmakus() {
    _discardPendingRasterWork();
    for (var e in _scrollDanmakuItems) {
      e.dispose();
    }
    _scrollDanmakuItems.clear();
    for (var e in _staticDanmakuItems.value) {
      e.dispose();
    }
    _staticDanmakuItems.clear();
    for (var e in _specialDanmakuItems) {
      e.dispose();
    }
    _specialDanmakuItems.clear();
  }

  /// 确定滚动弹幕是否可以添加
  bool _scrollCanAddToTrack(double yPosition, double newDanmakuWidth) {
    for (DanmakuItem item in _scrollDanmakuItems) {
      if (item.yPosition == yPosition) {
        final existingEndPosition = item.xPosition + item.width;
        // 首先保证进入屏幕时不发生重叠，其次保证知道移出屏幕前不与速度慢的弹幕(弹幕宽度较小)发生重叠
        if (_viewWidth - existingEndPosition < 0) {
          return false;
        }
        if (item.width < newDanmakuWidth) {
          if ((1 -
                  ((_viewWidth - item.xPosition) / (item.width + _viewWidth))) >
              ((_viewWidth) / (_viewWidth + newDanmakuWidth))) {
            return false;
          }
        }
      }
    }
    return true;
  }

  /// 确定顶部弹幕是否可以添加
  bool _topCanAddToTrack(double yPosition) {
    for (DanmakuItem item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.top &&
          item.yPosition == yPosition) {
        return false;
      }
    }
    return true;
  }

  /// 确定底部弹幕是否可以添加
  bool _bottomCanAddToTrack(double yPosition) {
    for (DanmakuItem item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.bottom &&
          item.yPosition == yPosition) {
        return false;
      }
    }
    return true;
  }

  @pragma("vm:prefer-inline")
  void _lazyTick(int tick) {
    // 移除屏幕外滚动弹幕（包含超时兜底，防止异常情况下长期滞留）
    _scrollDanmakuItems.removeWhere((item) => item.needRemove(
          item.expired ||
              (!item.suspend &&
                  item.drawTick != null &&
                  (tick - item.drawTick!) >
                      _option.durationInMilliseconds + 2000),
        ));
    // 移除静态弹幕
    _staticDanmakuItems.removeWhere((item) => item.needRemove(!item.suspend &&
        item.drawTick != null &&
        (tick - item.drawTick!) >= _option.staticDurationInMilliseconds));
    // 移除高级弹幕
    final hadSpecial = _specialDanmakuItems.isNotEmpty;
    _specialDanmakuItems.removeWhere((item) => item.needRemove(item.expired));
    if (hadSpecial && _specialDanmakuItems.isEmpty) {
      _specialTickNotifier.refresh();
    }
    // 暂停动画
    if (_scrollDanmakuItems.isEmpty &&
        _specialDanmakuItems.isEmpty &&
        _staticDanmakuItems.value.isEmpty &&
        _ticker.isActive) {
      _lastTick = tick;
      _stopTicker();
    }
  }

  void _calcTracks() {
    _trackCount = (_viewHeight * _option.area / _danmakuHeight).floor();

    /// 为字幕留出余量
    if (_option.safeArea && _option.area == 1.0) {
      _trackCount = _trackCount - 1;
    }

    _trackYPositions = List<double>.generate(
        _trackCount, (i) => i * _danmakuHeight,
        growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        /// 计算视图宽度
        final viewWidth = constraints.maxWidth;
        final viewHeight = constraints.maxHeight;
        final widthChanged = _viewWidth != viewWidth;
        _viewWidth = viewWidth;
        if (_viewHeight != viewHeight || widthChanged) {
          _viewHeight = viewHeight;
          _calcTracks();
        }
        // 全屏收回窗口时宽度会大幅缩小，按旧宽度出生的弹幕已经跑到视口右侧
        // 之外：它们画不出来，却一直占着轨道名额，新弹幕因此永远排不进来。
        // 尺寸一变小就当场回收，让轨道和节流计数立刻回到干净状态。
        if (widthChanged) {
          _reapUnpaintable();
        }

        return ClipRect(
          child: ValueListenableBuilder<double>(
            valueListenable: _opacityNotifier,
            builder: (context, opacity, child) {
              return Opacity(opacity: opacity, child: child);
            },
            child: IgnorePointer(
              child: Stack(
                children: [
                  RepaintBoundary.wrap(
                    ValueListenableBuilder(
                      valueListenable: _tickNotifier,
                      builder: (context, value, child) {
                        return CustomPaint(
                          willChange: _running,
                          painter: ScrollDanmakuPainter(
                            imageChanges: _imageChanges,
                            length: _scrollDanmakuItems.length,
                            danmakuItems: _scrollDanmakuItems,
                            durationInMilliseconds:
                                _option.durationInMilliseconds,
                            fontSize: _option.fontSize,
                            fontWeight: _option.fontWeight,
                            strokeWidth: _option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            running: _running,
                            tick: value,
                          ),
                          size: Size.infinite,
                        );
                      },
                    ),
                    0,
                  ),
                  RepaintBoundary.wrap(
                    ValueListenableBuilder(
                      valueListenable: _staticDanmakuItems,
                      builder: (context, value, child) {
                        return CustomPaint(
                          painter: StaticDanmakuPainter(
                            imageChanges: _imageChanges,
                            length: value.length,
                            danmakuItems: value,
                            staticDurationInMilliseconds:
                                _option.staticDurationInMilliseconds,
                            fontSize: _option.fontSize,
                            fontWeight: _option.fontWeight,
                            strokeWidth: _option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            tick: _tickNotifier.value,
                          ),
                          size: Size.infinite,
                        );
                      },
                    ),
                    1,
                  ),
                  RepaintBoundary.wrap(
                    IgnorePointer(
                        child: ValueListenableBuilder(
                      valueListenable: _specialTickNotifier,
                      builder: (context, value, child) {
                        return CustomPaint(
                          willChange: _running,
                          painter: SpecialDanmakuPainter(
                            length: _specialDanmakuItems.length,
                            danmakuItems: _specialDanmakuItems,
                            fontSize: _option.fontSize,
                            fontWeight: _option.fontWeight,
                            strokeWidth: _option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            running: _running,
                            tick: value,
                          ),
                          size: Size.infinite,
                        );
                      },
                    )),
                    2,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Iterable<DanmakuItem<T>> hitDanmaku(
      List<DanmakuItem<T>> danmakuItems, Offset position) sync* {
    if (danmakuItems.isNotEmpty) {
      final dy = position.dy;
      for (var i in danmakuItems.reversed) {
        final double danmakuY0;
        final double danmakuY1;
        if (i.content.type == DanmakuItemType.bottom) {
          danmakuY1 = _viewHeight - i.yPosition;
          danmakuY0 = danmakuY1 - i.height;
        } else {
          assert(i.content.type != DanmakuItemType.special);
          danmakuY0 = i.yPosition;
          danmakuY1 = danmakuY0 + i.height;
        }

        if (danmakuY0 <= dy && dy <= danmakuY1) {
          final dx = position.dx;
          if (i.xPosition <= dx && dx <= i.xPosition + i.width) {
            yield i;
          }
        }
      }
    }
  }

  DanmakuItem<T>? hitSingleDanmaku(
      List<DanmakuItem<T>> danmakuItems, Offset position) {
    if (danmakuItems.isNotEmpty) {
      final dy = position.dy;
      for (var i in danmakuItems.reversed) {
        final double danmakuY0;
        final double danmakuY1;
        if (i.content.type == DanmakuItemType.bottom) {
          danmakuY1 = _viewHeight - i.yPosition;
          danmakuY0 = danmakuY1 - i.height;
        } else {
          assert(i.content.type != DanmakuItemType.special);
          danmakuY0 = i.yPosition;
          danmakuY1 = danmakuY0 + i.height;
        }

        if (danmakuY0 <= dy && dy <= danmakuY1) {
          final dx = position.dx;
          if (i.xPosition <= dx && dx <= i.xPosition + i.width) {
            return i;
          }
        }
      }
    }
    return null;
  }

  Iterable<DanmakuItem<T>> findDanmaku(Offset pos) =>
      hitDanmaku(_staticDanmakuItems.value, pos)
          .followedBy(hitDanmaku(_scrollDanmakuItems, pos));

  DanmakuItem<T>? findSingleDanmaku(Offset pos) =>
      hitSingleDanmaku(_staticDanmakuItems.value, pos) ??
      hitSingleDanmaku(_scrollDanmakuItems, pos);
}

class ListValueNotifier<T> extends ValueNotifier<List<T>> {
  ListValueNotifier(super.value);

  void add(T item) {
    value.add(item);
    notifyListeners();
  }

  void clear() {
    if (value.isNotEmpty) {
      value.clear();
      notifyListeners();
    }
  }

  void removeWhere(bool Function(T element) test) {
    if (value.removeWhereUnsafe(test)) {
      notifyListeners();
    }
  }
}

extension ValueNotifierExt<T> on ValueNotifier<T> {
  @pragma("vm:prefer-inline")
  void refresh() {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    notifyListeners();
  }
}

extension<E> on List<E> {
  bool removeWhereUnsafe(bool Function(E) test) {
    int write = 0;
    final length = this.length;
    for (int read = 0; read < length; read++) {
      final element = this[read];
      if (!test(element)) {
        if (write < read) this[write] = element;
        write++;
      }
    }
    if (length != write) {
      this.length = write;
      return true;
    }
    return false;
  }
}
