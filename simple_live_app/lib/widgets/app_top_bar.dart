import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:simple_live_app/services/desktop_window_mode.dart';
import 'package:simple_live_app/widgets/windows_window_chrome.dart';
import 'package:window_manager/window_manager.dart';

PreferredSizeWidget appTopBar(
  BuildContext context, {
  Widget? title,
  Widget? leading,
  List<Widget>? actions,
  Widget? flexibleSpace,
  double? titleSpacing,
  bool? centerTitle,
}) {
  if (!WindowsWindowChrome.enabledOf(context)) {
    return AppBar(
      title: title,
      leading: leading,
      actions: actions,
      flexibleSpace: flexibleSpace,
      titleSpacing: titleSpacing,
      centerTitle: centerTitle,
    );
  }

  return PreferredSize(
    preferredSize: const Size.fromHeight(WindowsWindowChrome.height),
    child: LayoutBuilder(builder: (context, constraints) {
      final actionWidth = math.max(
        48.0,
        constraints.maxWidth - WindowsWindowChrome.reservedWidth - 112,
      );
      return AppBar(
        title: title,
        leading: leading,
        centerTitle: centerTitle ?? false,
        titleSpacing: titleSpacing ?? 12,
        toolbarHeight: WindowsWindowChrome.height,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        flexibleSpace: const WindowDragArea(),
        actionsPadding: const EdgeInsets.only(
          right: WindowsWindowChrome.reservedWidth,
        ),
        actions: [
          if (actions != null && actions.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: actionWidth),
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    ...ScrollConfiguration.of(context).dragDevices,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: SingleChildScrollView(
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ),
            )
          else
            const SizedBox.shrink(),
        ],
      );
    }),
  );
}

class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onPanStart: (_) => unawaited(windowManager.startDragging()),
      onDoubleTap: () =>
          unawaited(DesktopWindowMode.channel.invokeMethod('toggleMaximize')),
      child: const SizedBox.expand(),
    );
  }
}
