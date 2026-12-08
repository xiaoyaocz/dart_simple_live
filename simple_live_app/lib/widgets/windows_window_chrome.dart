import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/services/desktop_window_mode.dart';

/// The caption stays outside the Navigator so route transitions cannot move it.
class WindowsWindowChrome extends StatefulWidget {
  const WindowsWindowChrome({super.key, required this.child});

  static const height = 48.0;
  static const buttonWidth = 44.0;
  static const dragWidth = 32.0;
  static const reservedWidth = 3 * buttonWidth + dragWidth;

  static bool enabledOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_WindowsChromeScope>() != null;

  final Widget child;

  @override
  State<WindowsWindowChrome> createState() => _WindowsWindowChromeState();
}

class _WindowsWindowChromeState extends State<WindowsWindowChrome> {
  static const _channel = DesktopWindowMode.channel;
  bool _hidden = false;
  bool _maximized = false;
  bool _maximizeHovered = false;
  bool _maximizePressed = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_handleNativeMessage);
    unawaited(_configure());
  }

  Future<void> _configure() async {
    final state = await _channel.invokeMapMethod<String, bool>('configure', {
      'height': WindowsWindowChrome.height,
      'buttonWidth': WindowsWindowChrome.buttonWidth,
      'dragWidth': WindowsWindowChrome.dragWidth,
    });
    _updateState(state);
  }

  Future<void> _handleNativeMessage(MethodCall call) async {
    if (call.method == 'state' && call.arguments is Map) {
      _updateState(call.arguments as Map);
    }
  }

  void _updateState(Map<dynamic, dynamic>? state) {
    if (!mounted || state == null) return;
    final hidden = state['hidden'] == true;
    final maximized = state['maximized'] == true;
    final hovered = state['maximizeHovered'] == true;
    final pressed = state['maximizePressed'] == true;
    if (hidden == _hidden &&
        maximized == _maximized &&
        hovered == _maximizeHovered &&
        pressed == _maximizePressed) {
      return;
    }
    setState(() {
      _hidden = hidden;
      _maximized = maximized;
      _maximizeHovered = hovered;
      _maximizePressed = pressed;
    });
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  static void _command(String name) =>
      unawaited(_channel.invokeMethod<void>(name));

  @override
  Widget build(BuildContext context) {
    return Overlay.wrap(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _WindowsChromeScope(child: widget.child),
          if (!_hidden)
            Positioned(
              top: 0,
              right: 0,
              height: WindowsWindowChrome.height,
              child: Material(
                type: MaterialType.transparency,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: WindowsWindowChrome.dragWidth),
                    _button('最小化', Icons.remove, 'minimize'),
                    _button(
                      _maximized ? '还原' : '最大化',
                      _maximized ? Icons.filter_none : Icons.crop_square,
                      'toggleMaximize',
                      nativeHighlight: _maximizeHovered
                          ? (_maximizePressed ? 0.16 : 0.09)
                          : 0,
                    ),
                    _button('关闭', Icons.close, 'close', isClose: true),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _button(
    String label,
    IconData icon,
    String command, {
    bool isClose = false,
    double nativeHighlight = 0,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final ink = theme.colorScheme.onSurface;
    final foreground = WidgetStateProperty.resolveWith<Color?>((states) {
      if (isClose &&
          (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed))) {
        return Colors.white;
      }
      return ink;
    });
    final background = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return isClose
            ? const Color(0xffae1724)
            : (isDark ? ink.withValues(alpha: 0.16) : AppColors.lightSelected);
      }
      if (states.contains(WidgetState.hovered)) {
        return isClose
            ? const Color(0xffc42b37)
            : (isDark ? ink.withValues(alpha: 0.09) : AppColors.lightHover);
      }
      if (nativeHighlight > 0) {
        return isDark
            ? ink.withValues(alpha: nativeHighlight)
            : (nativeHighlight >= 0.12
                ? AppColors.lightSelected
                : AppColors.lightHover);
      }
      return Colors.transparent;
    });

    return SizedBox(
      width: WindowsWindowChrome.buttonWidth,
      height: WindowsWindowChrome.height,
      child: IconButton(
        tooltip: label,
        icon: Icon(icon, size: 16),
        onPressed: () => _command(command),
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
          foregroundColor: foreground,
          backgroundColor: background,
        ),
      ),
    );
  }
}

class _WindowsChromeScope extends InheritedWidget {
  const _WindowsChromeScope({required super.child});

  @override
  bool updateShouldNotify(_WindowsChromeScope oldWidget) => false;
}
