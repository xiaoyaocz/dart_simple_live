import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// Per-room immutable widget cache for chat items keyed by [LiveMessage] identity.
///
/// Invalidates automatically whenever visual parameters (theme, light chat mode,
/// font size, bubble style, emoticon/self-identity revision) change, and otherwise
/// returns identical [Widget] instances so Flutter's element tree skips rebuilding
/// unchanged messages when new messages append or scroll.
class ChatMessageWidgetCache {
  ChatMessageWidgetCache({this.maxEntries = 1200});

  final int maxEntries;
  final LinkedHashMap<LiveMessage, Widget> _entries =
      LinkedHashMap<LiveMessage, Widget>.identity();
  Object? _signature;
  int hitCount = 0;
  int missCount = 0;

  int get length => _entries.length;
  Object? get signature => _signature;

  void syncSignature(Object signature) {
    if (_signature == signature) return;
    _signature = signature;
    _entries.clear();
  }

  Widget getOrBuild(LiveMessage message, Widget Function() builder) {
    final cached = _entries.remove(message);
    if (cached != null) {
      _entries[message] = cached;
      hitCount++;
      return cached;
    }
    missCount++;
    final built = builder();
    if (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[message] = built;
    return built;
  }

  void clear() {
    _entries.clear();
    _signature = null;
  }
}
