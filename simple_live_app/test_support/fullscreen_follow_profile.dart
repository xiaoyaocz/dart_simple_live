import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/fullscreen_follow_panel.dart';
import 'package:simple_live_app/services/desktop_window_mode.dart';
import 'package:simple_live_app/services/follow_service.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Follows extends FollowService {
  int refreshes = 0;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> loadData({bool updateStatus = true}) async => refreshes++;
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['huya']!, pRoomId: 'room0');
}

class _DummySlideOverlay extends StatefulWidget {
  const _DummySlideOverlay({required this.controller});

  final LiveRoomController controller;

  @override
  State<_DummySlideOverlay> createState() => _DummySlideOverlayState();
}

class _DummySlideOverlayState extends State<_DummySlideOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Worker _worker;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _worker = ever<bool>(widget.controller.followDrawerOpen, (open) {
      if (!mounted) return;
      _animController.duration =
          Duration(milliseconds: open ? 200 : 165);
      if (open) {
        _animController.forward();
      } else {
        _animController.reverse();
      }
    });
  }

  @override
  void dispose() {
    _worker.dispose();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topRight,
      child: AnimatedBuilder(
        animation: _animController,
        builder: (_, child) {
          final dx = (1.0 - _animController.value) * 800.0;
          return Transform.translate(
            offset: Offset(dx, 0),
            child: child,
          );
        },
        child: const SizedBox(
          width: 800,
          height: double.infinity,
          child: ColoredBox(color: Color(0x88112233)),
        ),
      ),
    );
  }
}

class _GlassWrapperOnlyOverlay extends StatefulWidget {
  const _GlassWrapperOnlyOverlay({
    required this.controller,
    this.useClipRRect = true,
    this.useGradients = true,
    this.useRepaintBoundary = true,
    this.useOffstage = true,
    this.useBorder = true,
    this.useScrim = true,
  });

  final LiveRoomController controller;
  final bool useClipRRect;
  final bool useGradients;
  final bool useRepaintBoundary;
  final bool useOffstage;
  final bool useBorder;
  final bool useScrim;

  @override
  State<_GlassWrapperOnlyOverlay> createState() =>
      _GlassWrapperOnlyOverlayState();
}

class _GlassWrapperOnlyOverlayState extends State<_GlassWrapperOnlyOverlay>
    with SingleTickerProviderStateMixin {
  static const Duration _openDuration = Duration(milliseconds: 200);
  static const Duration _closeDuration = Duration(milliseconds: 165);

  late final AnimationController _animController;
  late final Worker _worker;
  late Animation<double> _slideAnimation;
  bool _visible = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: _openDuration,
    )..addStatusListener(_onAnimStatus);
    _slideAnimation = const AlwaysStoppedAnimation<double>(0.0);
    _worker = ever<bool>(widget.controller.followDrawerOpen, _onOpenChanged);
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
    _animController.forward(from: 0);
  }

  void _onOpenChanged(bool open) {
    if (!mounted) return;
    if (open) {
      if (_visible) {
        if (!_opening ||
            (!_animController.isAnimating && _slideAnimation.value < 1.0)) {
          _animateTo(true);
        }
        return;
      }
      setState(() => _visible = true);
      _animateTo(true);
    } else {
      if (!_visible) return;
      if (!_opening && _animController.isAnimating) return;
      _animateTo(false);
    }
  }

  void _onAnimStatus(AnimationStatus status) {
    if (!mounted || status != AnimationStatus.completed) return;
    if (!_opening && _visible) {
      setState(() => _visible = false);
    }
  }

  @override
  void dispose() {
    _worker.dispose();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final panelWidth = computeFullscreenFollowLayout(
      screenSize,
      mediaPadding,
      isMobile: false,
    ).panelWidth;
    final edgeInset = mediaPadding.right;
    const panelRadius = BorderRadius.only(
      topLeft: Radius.circular(16.0),
      bottomLeft: Radius.circular(16.0),
    );
    final slideTravel = panelWidth + edgeInset + 18.0;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

    final edgeShadow = IgnorePointer(
      child: SizedBox(
        width: 18,
        child: widget.useGradients
            ? DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: [
                      Colors.black.withAlpha(isDark ? 68 : 26),
                      Colors.transparent,
                    ],
                  ),
                ),
              )
            : ColoredBox(color: Colors.black.withAlpha(isDark ? 68 : 26)),
      ),
    );

    Widget panelBody = const Material(
      type: MaterialType.transparency,
      child: SizedBox.expand(),
    );
    if (widget.useBorder) {
      panelBody = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(
            color: Colors.white.withAlpha(46),
            width: 0.9,
          ),
          borderRadius: panelRadius,
        ),
        child: panelBody,
      );
    }
    if (widget.useGradients) {
      panelBody = DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Color.fromARGB(166, 15, 20, 29),
              Color.fromARGB(202, 10, 14, 22),
            ],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withAlpha(18),
                Colors.transparent,
                Colors.white.withAlpha(6),
              ],
              stops: const [0.0, 0.36, 1.0],
            ),
          ),
          child: panelBody,
        ),
      );
    } else {
      panelBody = DecoratedBox(
        decoration: const BoxDecoration(
          color: Color.fromARGB(190, 12, 16, 24),
        ),
        child: panelBody,
      );
    }

    Widget glassPanel = SizedBox(
      width: panelWidth + edgeInset,
      child: panelBody,
    );
    if (widget.useClipRRect) {
      glassPanel = ClipRRect(
        borderRadius: panelRadius,
        child: glassPanel,
      );
    }

    Widget slidingPanel = SizedBox(
      height: screenSize.height,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [edgeShadow, glassPanel],
      ),
    );
    if (widget.useRepaintBoundary) {
      slidingPanel = RepaintBoundary(child: slidingPanel);
    }

    Widget content = Stack(
      children: [
        if (widget.useScrim)
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _animController,
              builder: (_, __) {
                final alpha =
                    (_slideAnimation.value.clamp(0.0, 1.0) * 14).round();
                return ColoredBox(color: Color.fromARGB(alpha, 0, 0, 0));
              },
            ),
          )
        else
          const SizedBox.shrink(),
        Align(
          alignment: Alignment.topRight,
          child: AnimatedBuilder(
            animation: _animController,
            builder: (_, child) {
              final dx = fullscreenFollowSlideOffset(
                progress: _slideAnimation.value,
                travel: slideTravel,
                devicePixelRatio: devicePixelRatio,
              );
              return Transform.translate(
                offset: Offset(dx, 0),
                child: child,
              );
            },
            child: slidingPanel,
          ),
        ),
      ],
    );
    if (widget.useRepaintBoundary) {
      content = RepaintBoundary(child: content);
    }
    if (widget.useOffstage) {
      content = Offstage(offstage: !_visible, child: content);
    }
    return Positioned.fill(child: content);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final directory = Platform.environment['SL_DRAWER_BENCH']!;
  final label = Platform.environment['SL_DRAWER_RUN']!;
  final mode = Platform.environment['SL_DRAWER_MODE'] ?? 'both';
  final probe = Platform.environment['SL_DRAWER_PROBE'] ?? 'full';
  final counts = <String, int>{};
  final avatar = await File('$directory/avatar.jpg').readAsBytes();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var phase = 'startup';
  server.listen((request) async {
    counts.update(phase, (count) => count + 1, ifAbsent: () => 1);
    request.response.headers.contentType = ContentType('image', 'jpeg');
    request.response.add(avatar);
    await request.response.close();
  });
  Get.put<AppSettingsController>(_Settings())
      .siteSort.assignAll(['huya', 'bilibili']);
  final service = Get.put<FollowService>(_Follows()) as _Follows;
  final users = probe == 'panel_empty_list'
      ? <FollowUser>[]
      : [
          for (var i = 0; i < 1600; i++)
            FollowUser(
              id: 'huya_room$i',
              roomId: 'room$i',
              siteId: 'huya',
              userName: '主播 $i',
              face: probe == 'panel_no_avatars'
                  ? ''
                  : 'http://127.0.0.1:${server.port}/$i.jpg',
              addTime: DateTime(2026),
              categoryName: '分类 ${i % 160}',
            )
              ..heat = i
              ..liveStatus.value = 2,
        ];
  if (users.isNotEmpty) {
    service.followList.assignAll(users);
    service.liveList.assignAll(users);
  }

  final player = Player();
  final video = VideoController(player);
  final room = _Room();
  final frames = <FrameTiming>[];
  WidgetsBinding.instance.addTimingsCallback(frames.addAll);
  runApp(MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        if (mode != 'no_video')
          RepaintBoundary(child: Video(controller: video, controls: NoVideoControls))
        else
          const ColoredBox(color: Colors.black),
        if (probe == 'wrapper_only' || probe.startsWith('w_no_'))
          _GlassWrapperOnlyOverlay(
            controller: room,
            useClipRRect: probe != 'w_no_clip',
            useGradients: probe != 'w_no_gradient',
            useRepaintBoundary: probe != 'w_no_rb',
            useOffstage: probe != 'w_no_offstage',
            useBorder: probe != 'w_no_border',
            useScrim: probe != 'w_no_scrim',
          )
        else if (mode == 'video_only')
          _DummySlideOverlay(controller: room)
        else
          FullscreenFollowDrawerOverlay(controller: room),
      ]),
    ),
  ));
  await WidgetsBinding.instance.endOfFrame;
  await DesktopWindowMode.setFullScreen(true);
  if (mode != 'no_video') {
    await player.setVolume(0);
    await player.setPlaylistMode(PlaylistMode.single);
    await player.open(Media('$directory/video.mp4'));
    await player.stream.position.firstWhere((position) => position > Duration.zero)
        .timeout(const Duration(seconds: 10));
  } else {
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  final spans = <(String, int, int, List<(String, int)>)>[];
  var activeEvents = <(String, int)>[];
  Future<void> measure(String name, Future<void> Function() run) async {
    phase = name;
    final events = <(String, int)>[];
    activeEvents = events;
    final start = Timeline.now;
    await run();
    spans.add((name, start, Timeline.now, events));
    phase = 'idle';
  }
  void mark(String name) => activeEvents.add((name, Timeline.now));

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
  var playbackStops = 0;
  final playback = player.stream.playing.listen((playing) {
    if (!playing) playbackStops++;
  });
  await measure('firstOpen', () async {
    mark('firstOpen:open');
    room.openFollowDrawer();
    await wait(330);
  });
  await wait(450);
  await measure('firstClose', () async {
    mark('firstClose:close');
    room.closeFollowDrawer();
    await wait(250);
  });
  await wait(250);
  await measure('repeated', () async {
    for (var i = 0; i < 8; i++) {
      mark('repeated:open#$i');
      room.openFollowDrawer();
      await wait(265);
      mark('repeated:close#$i');
      room.closeFollowDrawer();
      await wait(225);
    }
  });
  await wait(250);
  await measure('rapidWithUpdates', () async {
    for (var i = 0; i < 10; i++) {
      mark('rapid:open#$i');
      room.openFollowDrawer();
      await wait(42);
      if (users.isNotEmpty) {
        users[i].liveStatus.value = i.isEven ? 1 : 2;
        service.liveList.assignAll(
          users.where((user) => user.liveStatus.value == 2),
        );
      }
      mark('rapid:close#$i');
      room.closeFollowDrawer();
      await wait(38);
    }
    await wait(260);
  });
  await wait(800);
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final spanFrames = {
    for (final (name, start, end, events) in spans)
      name: (
        start,
        events,
        frames.where((frame) {
          final time = frame.timestampInMicroseconds(FramePhase.buildStart);
          return time >= start && time <= end;
        }).toList(),
      ),
  };
  final output = {
    'mode': mode,
    'probe': probe,
    'dpi': view.devicePixelRatio,
    'resolution': view.physicalSize.toString(),
    'refreshHz': view.display.refreshRate,
    'followed': users.length,
    'playbackStops': playbackStops,
    'video': player.state.videoParams.toString(),
    'videoDurationMs': player.state.duration.inMilliseconds,
    'refreshes': service.refreshes,
    'avatarsPerPhase': counts,
    'memoryBytes': ProcessInfo.currentRss,
    'timings': {
      for (final entry in spanFrames.entries) entry.key: _stats(entry.value.$3),
    },
    'details': {
      for (final entry in spanFrames.entries)
        entry.key: _frameDetails(entry.value.$3, entry.value.$1, entry.value.$2),
    },
  };
  await File('$directory/$label.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert(output),
  );
  await playback.cancel();
  await player.dispose();
  await server.close(force: true);
  exit(0);
}

List<Map<String, Object>> _frameDetails(
  List<FrameTiming> phaseFrames,
  int phaseStartUs,
  List<(String, int)> phaseEvents,
) {
  final details = <Map<String, Object>>[];
  for (var i = 0; i < phaseFrames.length; i++) {
    final frame = phaseFrames[i];
    final uiMs = frame.buildDuration.inMicroseconds / 1000.0;
    final rasterMs = frame.rasterDuration.inMicroseconds / 1000.0;
    if (i >= 8 && uiMs <= 6.0 && rasterMs <= 12.0) continue;
    final buildStart = frame.timestampInMicroseconds(FramePhase.buildStart);
    (String, int)? latest;
    for (final ev in phaseEvents) {
      if (ev.$2 <= buildStart) {
        latest = ev;
      } else {
        break;
      }
    }
    details.add({
      'idx': i,
      'tMs': double.parse(((buildStart - phaseStartUs) / 1000.0).toStringAsFixed(1)),
      'sinceEvent': latest == null
          ? 'none'
          : '${latest.$1}+${((buildStart - latest.$2) / 1000.0).toStringAsFixed(1)}ms',
      'uiMs': double.parse(uiMs.toStringAsFixed(3)),
      'rasterMs': double.parse(rasterMs.toStringAsFixed(3)),
      'totalMs': double.parse((frame.totalSpan.inMicroseconds / 1000.0).toStringAsFixed(3)),
      'layerCacheCount': frame.layerCacheCount,
      'layerCacheMB': double.parse(frame.layerCacheMegabytes.toStringAsFixed(2)),
      'picCacheCount': frame.pictureCacheCount,
      'picCacheMB': double.parse(frame.pictureCacheMegabytes.toStringAsFixed(2)),
    });
  }
  return details;
}

Map<String, Object> _stats(List<FrameTiming> frames) {
  double percentile(Iterable<Duration> durations, double fraction) {
    final ordered = durations.map((d) => d.inMicroseconds).toList()..sort();
    if (ordered.isEmpty) return 0;
    return ordered[((ordered.length - 1) * fraction).ceil()] / 1000;
  }
  return {
    'frames': frames.length,
    'uiP95ms': percentile(frames.map((frame) => frame.buildDuration), .95),
    'uiMaxms': percentile(frames.map((frame) => frame.buildDuration), 1),
    'rasterP95ms': percentile(frames.map((frame) => frame.rasterDuration), .95),
    'rasterMaxms': percentile(frames.map((frame) => frame.rasterDuration), 1),
    'over16_67ms': frames.where((frame) =>
        frame.buildDuration.inMicroseconds > 16667 ||
        frame.rasterDuration.inMicroseconds > 16667).length,
  };
}
