import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_core/simple_live_core.dart';

class OfflineSnapshotCache {
  OfflineSnapshotCache({
    DateTime Function()? now,
    this.ttl = const Duration(hours: 24),
    bool enabled = false,
  })  : _now = now ?? DateTime.now,
        _enabled = enabled;

  static final OfflineSnapshotCache instance = OfflineSnapshotCache();
  static const String boxName = 'OfflineCache';
  static const int maxHomeRoomsPerSite = 30;

  final DateTime Function() _now;
  final Duration ttl;
  bool _enabled;
  bool get enabled => _enabled;

  void enable() {
    _enabled = true;
  }

  @visibleForTesting
  void resetForTest({bool enabled = false}) {
    _enabled = enabled;
    _memory.clear();
    _box = null;
  }

  final Map<String, String> _memory = <String, String>{};
  Box<String>? _box;

  Future<Box<String>?> _openBox() async {
    if (_box != null && _box!.isOpen) return _box;
    try {
      if (Hive.isBoxOpen(boxName)) {
        _box = Hive.box<String>(boxName);
      } else {
        _box = await Hive.openBox<String>(boxName);
      }
      return _box;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeRaw(String key, String jsonStr) async {
    _memory[key] = jsonStr;
    try {
      final box = await _openBox();
      await box?.put(key, jsonStr);
    } catch (_) {}
  }

  Future<String?> _readRaw(String key) async {
    final mem = _memory[key];
    if (mem != null) return mem;
    try {
      final box = await _openBox();
      final value = box?.get(key);
      if (value != null) _memory[key] = value;
      return value;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveHomeRooms(String siteId, List<LiveRoomItem> items) async {
    if (!_enabled || siteId.isEmpty || items.isEmpty) return;
    final capped = items.take(maxHomeRoomsPerSite).map((e) => {
          'roomId': e.roomId,
          'title': e.title,
          'cover': e.cover,
          'userName': e.userName,
          'online': e.online,
        }).toList();
    final payload = jsonEncode({
      'at': _now().millisecondsSinceEpoch,
      'items': capped,
    });
    await _writeRaw('home_$siteId', payload);
  }

  Future<List<LiveRoomItem>> loadHomeRooms(String siteId) async {
    if (!_enabled || siteId.isEmpty) return const [];
    final raw = await _readRaw('home_$siteId');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final atMs = decoded['at'];
      if (atMs is! int) return const [];
      final at = DateTime.fromMillisecondsSinceEpoch(atMs);
      if (_now().difference(at) >= ttl) return const [];
      final list = decoded['items'];
      if (list is! List) return const [];
      final out = <LiveRoomItem>[];
      for (final item in list) {
        if (item is! Map) continue;
        final roomId = item['roomId']?.toString() ?? '';
        if (roomId.isEmpty) continue;
        out.add(LiveRoomItem(
          roomId: roomId,
          title: item['title']?.toString() ?? '',
          cover: item['cover']?.toString() ?? '',
          userName: item['userName']?.toString() ?? '',
          online: (item['online'] as num?)?.toInt() ?? 0,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCategories(String siteId, List<LiveCategory> items) async {
    if (!_enabled || siteId.isEmpty || items.isEmpty) return;
    final serialized = items
        .map((cat) => {
              'id': cat.id,
              'name': cat.name,
              'children': cat.children
                  .map((sub) => {
                        'id': sub.id,
                        'name': sub.name,
                        'parentId': sub.parentId,
                        'pic': sub.pic,
                      })
                  .toList(),
            })
        .toList();
    final payload = jsonEncode({
      'at': _now().millisecondsSinceEpoch,
      'items': serialized,
    });
    await _writeRaw('cat_$siteId', payload);
  }

  Future<List<LiveCategory>> loadCategories(String siteId) async {
    if (!_enabled || siteId.isEmpty) return const [];
    final raw = await _readRaw('cat_$siteId');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final atMs = decoded['at'];
      if (atMs is! int) return const [];
      final at = DateTime.fromMillisecondsSinceEpoch(atMs);
      if (_now().difference(at) >= ttl) return const [];
      final list = decoded['items'];
      if (list is! List) return const [];
      final out = <LiveCategory>[];
      for (final cat in list) {
        if (cat is! Map) continue;
        final childrenRaw = cat['children'];
        final children = <LiveSubCategory>[];
        if (childrenRaw is List) {
          for (final sub in childrenRaw) {
            if (sub is! Map) continue;
            children.add(LiveSubCategory(
              id: sub['id']?.toString() ?? '',
              name: sub['name']?.toString() ?? '',
              parentId: sub['parentId']?.toString() ?? '',
              pic: sub['pic']?.toString(),
            ));
          }
        }
        out.add(LiveCategory(
          id: cat['id']?.toString() ?? '',
          name: cat['name']?.toString() ?? '',
          children: children,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> clear() async {
    _memory.clear();
    try {
      final box = await _openBox();
      await box?.clear();
    } catch (_) {}
  }
}
