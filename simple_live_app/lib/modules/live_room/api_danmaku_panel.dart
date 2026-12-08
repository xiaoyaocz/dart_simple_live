import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:simple_live_app/services/bilibili_danmaku_sender.dart';
import 'package:simple_live_app/services/danmaku_sender.dart';
import 'package:simple_live_app/services/douyu_native_sender.dart';
import 'package:simple_live_app/services/search_danmaku_credentials.dart';
import 'package:simple_live_app/services/room_emoticons.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:simple_live_app/services/official_composer_transport.dart';
import 'official_danmaku_panel.dart';
import 'danmaku_composer.dart';

/// API-capable platforms do not load a second full live page to show an input.
class ApiDanmakuPanel extends StatefulWidget {
  const ApiDanmakuPanel(
      {super.key,
      required this.siteId,
      required this.roomId,
      required this.focusRequest,
      required this.resolveLoginView,
      this.isCurrent,
      this.emoticons,
      this.onMessageSent,
      this.roomUri,
      this.searchEnvironment,
      this.confirmationRoomIds = const [],
      this.onSelfNameDetected,
      this.onIdentityDetected,
      this.senderFactory,
      this.deferOfficialHost = false,
      this.officialHostReady = true,
      this.lazyOfficialHost = false,
      this.isAndroidHost,
      this.onSendResult});
  final String siteId, roomId;
  final int focusRequest;
  final SearchLoginView? Function() resolveLoginView;
  final bool Function()? isCurrent;
  final RoomEmoticons? Function()? emoticons;
  final ValueChanged<String>? onMessageSent;
  final Uri? roomUri;
  final Future<WebViewEnvironment?>? searchEnvironment;
  final List<String> confirmationRoomIds;
  final ValueChanged<String>? onSelfNameDetected;
  final void Function(String? userId, String? userName)? onIdentityDetected;
  final DanmakuSender Function(DanmakuCredentials)? senderFactory;
  final bool deferOfficialHost;
  final bool officialHostReady;
  final bool lazyOfficialHost;
  final bool? isAndroidHost;
  final ValueChanged<DanmakuSendResult>? onSendResult;
  @override
  State<ApiDanmakuPanel> createState() => _ApiDanmakuPanelState();
}

class _ApiDanmakuPanelState extends State<ApiDanmakuPanel> {
  final draft = TextEditingController();
  late final SearchDanmakuCredentials credentials;
  late final DanmakuSender sender;
  OfficialComposerTransport? _officialTransport;
  bool _mountOfficialHost = true;
  Timer? _officialHostFallbackTimer;
  final _message = ValueNotifier('使用搜索网页的登录态发送');
  String get message => _message.value;
  set message(String value) => _message.value = value;
  DialogRoute<void>? _floatingRoute;
  bool sending = false;
  bool get _isAndroid => widget.isAndroidHost ?? Platform.isAndroid;
  @override
  void initState() {
    super.initState();
    credentials = SearchDanmakuCredentials(
        siteId: widget.siteId,
        resolveView: widget.resolveLoginView,
        isAndroid: widget.isAndroidHost);
    Future<Map<String, String>> read(Uri uri) async {
      if (!mounted || widget.isCurrent?.call() == false) {
        throw StateError('Room changed');
      }
      final value = await credentials.read(uri);
      if (!mounted || widget.isCurrent?.call() == false) {
        throw StateError('Room changed');
      }
      if (widget.siteId == 'bilibili' &&
          value['DedeUserID']?.isNotEmpty == true) {
        widget.onIdentityDetected?.call(value['DedeUserID'], null);
      }
      return value;
    }

    if (widget.senderFactory == null &&
        const {'huya', 'douyin'}.contains(widget.siteId)) {
      _officialTransport = OfficialComposerTransport();
    }
    sender = widget.senderFactory?.call(read) ??
        _officialTransport ??
        switch (widget.siteId) {
          'bilibili' =>
            BilibiliDanmakuSender(roomId: widget.roomId, credentials: read),
          'douyu' => DouyuNativeSender(
              roomId: widget.roomId,
              credentials: read,
              onIdentity: (id) => widget.onIdentityDetected?.call(id, null)),
          _ => throw ArgumentError.value(
              widget.siteId, 'siteId', 'No API adapter'),
        };
    _mountOfficialHost = widget.lazyOfficialHost
        ? widget.focusRequest > 0
        : !widget.deferOfficialHost ||
            widget.officialHostReady ||
            widget.focusRequest > 0;
    if (_officialTransport != null &&
        !widget.lazyOfficialHost &&
        !_mountOfficialHost) {
      _officialHostFallbackTimer = Timer(const Duration(seconds: 3), () {
        _officialHostFallbackTimer = null;
        if (mounted && !_mountOfficialHost) {
          setState(() => _mountOfficialHost = true);
        }
      });
    }
    if (widget.focusRequest > 0) _requestFloatingComposer();
  }

  void _activateOfficialHost() {
    _officialHostFallbackTimer?.cancel();
    _officialHostFallbackTimer = null;
    if (!_mountOfficialHost && mounted) {
      setState(() => _mountOfficialHost = true);
    }
  }

  void _prepareComposer() {
    _activateOfficialHost();
    sender.prepare();
  }

  @override
  void didUpdateWidget(covariant ApiDanmakuPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.lazyOfficialHost &&
        !_mountOfficialHost &&
        (!widget.deferOfficialHost || widget.officialHostReady)) {
      _activateOfficialHost();
    }
    if (widget.focusRequest > oldWidget.focusRequest) {
      _activateOfficialHost();
      _requestFloatingComposer();
    }
  }

  void _requestFloatingComposer() {
    _activateOfficialHost();
    // Open after the room/Obx build, and only for the current room route.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.isCurrent?.call() == false ||
          _floatingRoute != null || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      unawaited(showDanmakuComposer(context,
          draft: draft, send: send, prepare: _prepareComposer,
          emoticons: widget.emoticons, status: _message,
          onRoute: (route) {
            _floatingRoute = route;
            // Keep the binding until the closing transition is disposed, not
            // just until Navigator.pop completes its result future.
            unawaited(route.completed.then((_) {
              if (identical(_floatingRoute, route)) _floatingRoute = null;
            }));
          }));
    });
  }

  Future<bool> send() async {
    _activateOfficialHost();
    if (sending || widget.isCurrent?.call() == false) return false;
    final text = draft.text;
    setState(() {
      sending = true;
      message = '正在等待平台确认…';
    });
    try {
      final wireText = widget.emoticons?.call()?.encodeForSend(text) ?? text;
      final result = await sender.send(wireText);
      if (!mounted || widget.isCurrent?.call() == false) return false;
      setState(() => message = result.message);
      widget.onSendResult?.call(result);
      if (result.sent && (result.userId != null || result.userName != null)) {
        widget.onIdentityDetected?.call(result.userId, result.userName);
      }
      if (result.status == 'login') widget.onIdentityDetected?.call(null, null);
      if (result.sent) widget.onMessageSent?.call(text);
      return result.sent;
    } catch (_) {
      const fallback =
          DanmakuSendResult('unknown', '发送结果未确认，请先查看聊天，避免重复发送');
      if (mounted) {
        setState(() => message = fallback.message);
        widget.onSendResult?.call(fallback);
      }
      return false;
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    _officialHostFallbackTimer?.cancel();
    _officialHostFallbackTimer = null;
    unawaited(sender.dispose());
    unawaited(credentials.dispose());
    void releaseDraft() {
      draft.dispose();
      _message.dispose();
    }
    final route = _floatingRoute;
    if (route == null) {
      releaseDraft();
    } else {
      // The dialog lives on Navigator, outside this panel's widget subtree.
      // Dismiss it on room change without mutating Navigator during teardown.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
      unawaited(route.completed.then((_) => releaseDraft()));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final officialPanel = _officialTransport != null && _mountOfficialHost
        ? OfficialDanmakuPanel(
            siteId: widget.siteId,
            siteName: widget.siteId,
            roomUri: widget.roomUri ??
                Uri.https(
                    widget.siteId == 'huya'
                        ? 'www.huya.com'
                        : 'live.douyin.com',
                    '/${widget.roomId}'),
            allowedRoomIds: [widget.roomId],
            confirmationRoomIds: widget.confirmationRoomIds,
            searchEnvironment: widget.searchEnvironment,
            composerTransport: _officialTransport,
            expanded: false,
            focusRequest: 0,
            isAndroidHost: _isAndroid,
            onExpandedChanged: (_) {},
            onFocusedChanged: (_) {},
            onSelfNameDetected: widget.onSelfNameDetected,
            onIdentityDetected: widget.onIdentityDetected,
            onConnectionMessage: (value) {
              if (mounted && !sending && widget.isCurrent?.call() != false) {
                setState(() => message = value);
              }
            },
          )
        : null;
    return Stack(children: [
      if (officialPanel != null)
        if (_isAndroid)
          officialPanel
        else
          Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 400,
              child: ExcludeFocus(
                  child: ExcludeSemantics(
                      child: IgnorePointer(
                          child: Opacity(opacity: 0, child: officialPanel))))),
      DanmakuComposer(
        draft: draft,
        send: send,
        emoticons: widget.emoticons,
        prepare: _prepareComposer,
        status: _message,
      ),
    ]);
  }
}
