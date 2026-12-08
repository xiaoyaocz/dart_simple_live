import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

/// Immutable snapshot of one room-entry startup trace (`P2-3`).
class StartupTraceRecord {
  const StartupTraceRecord({
    required this.siteId,
    required this.roomId,
    required this.startedAt,
    required this.networkClass,
    required this.deviceTier,
    required this.performanceMode,
    required this.usedPlayerPool,
    required this.detailSource,
    required this.hardwareDecoder,
    required this.marksMs,
    required this.stageDurationsMs,
    this.detailApiMs,
    this.detailHtmlMs,
    this.signMs,
    this.error,
  });

  final String siteId;
  final String roomId;
  final DateTime startedAt;
  final String networkClass;
  final String deviceTier;
  final int performanceMode;
  final bool usedPlayerPool;
  final String detailSource;
  final String hardwareDecoder;
  final Map<String, int> marksMs;
  final Map<String, int> stageDurationsMs;
  final int? detailApiMs;
  final int? detailHtmlMs;
  final int? signMs;
  final String? error;

  int? get totalToPositionMs => marksMs['position'];
  int? get totalToFirstFrameMs => marksMs['firstFrame'];

  Map<String, dynamic> toJson() => <String, dynamic>{
        'siteId': siteId,
        'roomId': roomId,
        'startedAt': startedAt.toIso8601String(),
        'networkClass': networkClass,
        'deviceTier': deviceTier,
        'performanceMode': performanceMode,
        'usedPlayerPool': usedPlayerPool,
        'detailSource': detailSource,
        'hardwareDecoder': hardwareDecoder,
        if (detailApiMs != null) 'detailApiMs': detailApiMs,
        if (detailHtmlMs != null) 'detailHtmlMs': detailHtmlMs,
        if (signMs != null) 'signMs': signMs,
        'marksMs': marksMs,
        'stageDurationsMs': stageDurationsMs,
        if (totalToPositionMs != null) 'totalToPositionMs': totalToPositionMs,
        if (totalToFirstFrameMs != null)
          'totalToFirstFrameMs': totalToFirstFrameMs,
        if (error != null) 'error': error,
      };

  String formatSummary() {
    final stages = stageDurationsMs.entries
        .map((e) => '${e.key} ${e.value}ms')
        .join(' · ');
    final hw = hardwareDecoder.isEmpty ? '未知' : hardwareDecoder;
    final total = totalToFirstFrameMs ?? totalToPositionMs;
    return [
      '详情源: $detailSource'
          '${detailApiMs != null ? ' (API ${detailApiMs}ms' : ''}'
          '${detailHtmlMs != null ? '/HTML ${detailHtmlMs}ms' : ''}'
          '${signMs != null && signMs! > 0 ? '/Sign ${signMs}ms' : ''}'
          '${detailApiMs != null ? ')' : ''}',
      '网络: $networkClass · 分级: $deviceTier(mode=$performanceMode) · 复用池: ${usedPlayerPool ? '是' : '否'} · 硬解: $hw',
      if (stages.isNotEmpty) '阶段耗时: $stages',
      if (total != null) '总耗时: ${total}ms',
      if (error != null) '异常: $error',
    ].join('\n');
  }
}

/// Active mutable startup session bound to a single room load attempt.
class StartupTraceSession {
  StartupTraceSession._(
    this._recorder, {
    required this.siteId,
    required this.roomId,
    required DateTime origin,
    required String networkClass,
    required String deviceTier,
    required int performanceMode,
    required bool usedPlayerPool,
    bool hasClickOrigin = false,
  })  : _startedAt = origin,
        _networkClass = networkClass,
        _deviceTier = deviceTier,
        _performanceMode = performanceMode,
        _usedPlayerPool = usedPlayerPool {
    _watch.start();
    if (hasClickOrigin) {
      final sinceClick = _recorder._now().difference(origin).inMilliseconds;
      _marksMs['pageInit'] = sinceClick < 0 ? 0 : sinceClick;
    } else {
      _marksMs['pageInit'] = 0;
    }
    _commit();
  }

  final StartupTraceRecorder _recorder;
  final String siteId;
  final String roomId;
  final DateTime _startedAt;
  final Stopwatch _watch = Stopwatch();
  final Map<String, int> _marksMs = <String, int>{};

  String _networkClass;
  String _deviceTier;
  int _performanceMode;
  bool _usedPlayerPool;
  String _detailSource = 'pending';
  String _hardwareDecoder = '';
  int? _detailApiMs;
  int? _detailHtmlMs;
  int? _signMs;
  String? _error;

  int get _baseOffset => _marksMs['pageInit'] ?? 0;

  void mark(String stage) {
    if (_marksMs.containsKey(stage)) return;
    _marksMs[stage] = _baseOffset + _watch.elapsedMilliseconds;
    _commit();
  }

  void setDetailMetadata({
    required String source,
    int? apiMs,
    int? htmlMs,
    int? signMs,
  }) {
    _detailSource = source;
    _detailApiMs = apiMs;
    _detailHtmlMs = htmlMs;
    _signMs = signMs;
    _commit();
  }

  void setEnvironment({
    String? networkClass,
    String? deviceTier,
    int? performanceMode,
    bool? usedPlayerPool,
  }) {
    if (networkClass != null) _networkClass = networkClass;
    if (deviceTier != null) _deviceTier = deviceTier;
    if (performanceMode != null) _performanceMode = performanceMode;
    if (usedPlayerPool != null) _usedPlayerPool = usedPlayerPool;
    _commit();
  }

  void setHardwareDecoder(String decoder) {
    final clean = decoder.trim();
    if (clean.isEmpty || _hardwareDecoder == clean) return;
    _hardwareDecoder = clean;
    _commit();
  }

  void recordError(Object error) {
    _error = error.toString();
    _commit();
  }

  StartupTraceRecord buildRecord() {
    const mainOrder = <String>[
      'pageInit',
      'detail',
      'qualities',
      'playUrl',
      'open',
      'position',
      'firstFrame',
    ];
    final durations = <String, int>{};
    var previous = 0;
    for (final stage in mainOrder) {
      final at = _marksMs[stage];
      if (at == null) continue;
      final delta = at - previous;
      durations[stage] = delta < 0 ? 0 : delta;
      previous = at;
    }
    return StartupTraceRecord(
      siteId: siteId,
      roomId: roomId,
      startedAt: _startedAt,
      networkClass: _networkClass,
      deviceTier: _deviceTier,
      performanceMode: _performanceMode,
      usedPlayerPool: _usedPlayerPool,
      detailSource: _detailSource,
      hardwareDecoder: _hardwareDecoder,
      marksMs: Map<String, int>.unmodifiable(_marksMs),
      stageDurationsMs: Map<String, int>.unmodifiable(durations),
      detailApiMs: _detailApiMs,
      detailHtmlMs: _detailHtmlMs,
      signMs: _signMs,
      error: _error,
    );
  }

  void _commit() {
    _recorder._replaceLatestForSession(this, buildRecord());
  }
}

/// Always-on ring buffer (`maxEntries = 20`) storing recent startup traces
/// regardless of `logEnable`, exportable as structured JSON (`P2-3`).
class StartupTraceRecorder {
  StartupTraceRecorder({
    this.maxEntries = 20,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final StartupTraceRecorder instance = StartupTraceRecorder();

  final int maxEntries;
  final DateTime Function() _now;
  final ListQueue<(StartupTraceSession, StartupTraceRecord)> _entries =
      ListQueue<(StartupTraceSession, StartupTraceRecord)>();

  final RxInt revision = 0.obs;

  String? _clickedSiteId;
  String? _clickedRoomId;
  DateTime? _clickedAt;

  /// Records room tile click timestamp before navigation starts.
  void markRoomClick(String siteId, String roomId) {
    _clickedSiteId = siteId;
    _clickedRoomId = roomId;
    _clickedAt = _now();
  }

  StartupTraceSession startSession({
    required String siteId,
    required String roomId,
    required String networkClass,
    required String deviceTier,
    required int performanceMode,
    bool usedPlayerPool = false,
  }) {
    var origin = _now();
    var hasClickOrigin = false;
    final clickedAt = _clickedAt;
    if (clickedAt != null &&
        _clickedSiteId == siteId &&
        _clickedRoomId == roomId &&
        origin.difference(clickedAt) <= const Duration(seconds: 5)) {
      origin = clickedAt;
      hasClickOrigin = true;
    }
    _clickedSiteId = null;
    _clickedRoomId = null;
    _clickedAt = null;

    final session = StartupTraceSession._(
      this,
      siteId: siteId,
      roomId: roomId,
      origin: origin,
      networkClass: networkClass,
      deviceTier: deviceTier,
      performanceMode: performanceMode,
      usedPlayerPool: usedPlayerPool,
      hasClickOrigin: hasClickOrigin,
    );
    _lastSession = session;
    return session;
  }

  StartupTraceSession? _lastSession;

  StartupTraceSession startAndTrackSession({
    required String siteId,
    required String roomId,
    required String networkClass,
    required String deviceTier,
    required int performanceMode,
    bool usedPlayerPool = false,
  }) {
    final session = startSession(
      siteId: siteId,
      roomId: roomId,
      networkClass: networkClass,
      deviceTier: deviceTier,
      performanceMode: performanceMode,
      usedPlayerPool: usedPlayerPool,
    );
    _lastSession = session;
    return session;
  }

  void _replaceLatestForSession(
    StartupTraceSession session,
    StartupTraceRecord record,
  ) {
    if (_entries.any((e) => identical(e.$1, session))) {
      final updated = _entries
          .map((e) => identical(e.$1, session) ? (session, record) : e)
          .toList(growable: false);
      _entries
        ..clear()
        ..addAll(updated);
    } else {
      while (_entries.length >= maxEntries) {
        _entries.removeFirst();
      }
      _entries.addLast((session, record));
    }
    revision.value++;
  }

  List<StartupTraceRecord> get records =>
      _entries.map((e) => e.$2).toList(growable: false);

  StartupTraceRecord? get latest => _entries.isEmpty ? null : _entries.last.$2;

  StartupTraceRecord? latestForRoom(String siteId, String roomId) {
    for (final entry in _entries.toList().reversed) {
      if (entry.$2.siteId == siteId && entry.$2.roomId == roomId) {
        return entry.$2;
      }
    }
    return null;
  }

  String exportJson() {
    final list = records.map((r) => r.toJson()).toList(growable: false);
    return const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
      'count': list.length,
      'capacity': maxEntries,
      if (_lastSession != null && list.isNotEmpty) 'latest': list.last,
      'traces': list,
    });
  }

  @visibleForTesting
  void clear() {
    _entries.clear();
    _clickedSiteId = null;
    _clickedRoomId = null;
    _clickedAt = null;
    _lastSession = null;
    revision.value++;
  }
}
