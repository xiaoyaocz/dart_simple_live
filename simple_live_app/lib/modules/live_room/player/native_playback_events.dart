import 'dart:async';
import 'dart:ffi';

import 'package:media_kit/generated/libmpv/bindings.dart';
// Use the exact binary that owns the player handle, including custom paths.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// Reads terminal events from a separate weak client. media_kit keeps its
/// own event queue, and opening or disposing this client cannot stop playback.
class NativePlaybackEvents {
  NativePlaybackEvents(int playerHandle, this.onFailure)
      : _mpv = MPV(DynamicLibrary.open(NativeLibrary.path)) {
    _client = _mpv.mpv_create_weak_client(
        Pointer<mpv_handle>.fromAddress(playerHandle), nullptr);
    if (_client == nullptr) throw StateError('Cannot observe libmpv events');
  }

  final MPV _mpv;
  final void Function(int revision, int error) onFailure;
  late Pointer<mpv_handle> _client;
  Timer? _poll;
  (int, int)? _target;
  int? _pendingRevision;
  int? _ignoreEntryId;
  int? _reportedRevision;
  bool _paused = false;

  bool get isDisposed => _client == nullptr;
  bool get tracking => _target != null;

  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    if (_client != nullptr && (_target != null || _pendingRevision != null)) {
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(milliseconds: 100), (_) => _drain());
      _drain();
    }
  }

  void reset() {
    _target = null;
    _pendingRevision = null;
    _ignoreEntryId = null;
    _reportedRevision = null;
    _poll?.cancel();
    _poll = null;
    _drain();
  }

  /// Marks an upcoming open attempt before [player.open] so sub-frame errors
  /// emitted before [track] obtains `playlist/0/id` are still captured.
  void beginOpen(int revision, {int? ignoreEntryId}) {
    if (_client == nullptr) return;
    _target = null;
    _pendingRevision = null;
    _ignoreEntryId = null;
    _poll?.cancel();
    _poll = null;
    _drain();
    if (_client == nullptr) return;
    _pendingRevision = revision;
    _ignoreEntryId = ignoreEntryId;
    if (_reportedRevision == revision) {
      _reportedRevision = null;
    }
  }

  void track(int revision, int entryId) {
    if (_client == nullptr) return;
    _poll?.cancel();
    _pendingRevision = null;
    _ignoreEntryId = null;
    _target = (revision, entryId);
    if (_paused) {
      _poll = null;
      return;
    }
    _poll = Timer.periodic(const Duration(milliseconds: 100), (_) => _drain());
    _drain();
  }

  /// Drains pending end-file events when `playlist/0/id` could not be read
  /// (e.g. instant HTTP 403/404 termination before querying playlist state).
  void finishOpenWithoutEntry(int revision) {
    if (_client == nullptr || _pendingRevision != revision) return;
    if (_paused) return;
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 100), (_) => _drain());
    _drain();
  }

  void _drain() {
    for (var i = 0; i < 128 && _client != nullptr; i++) {
      final event = _mpv.mpv_wait_event(_client, 0).ref;
      if (event.event_id == mpv_event_id.MPV_EVENT_NONE) return;
      if (event.event_id == mpv_event_id.MPV_EVENT_SHUTDOWN ||
          event.event_id == mpv_event_id.MPV_EVENT_QUEUE_OVERFLOW) {
        dispose();
        return;
      }
      if (event.event_id != mpv_event_id.MPV_EVENT_END_FILE) {
        continue;
      }
      final end = event.data.cast<mpv_event_end_file>().ref;
      if (end.reason != mpv_end_file_reason.MPV_END_FILE_REASON_ERROR) {
        continue;
      }
      final target = _target;
      int? reportRevision;
      if (target != null && end.playlist_entry_id == target.$2) {
        reportRevision = target.$1;
      } else if (target == null &&
          _pendingRevision != null &&
          (_ignoreEntryId == null || end.playlist_entry_id != _ignoreEntryId)) {
        reportRevision = _pendingRevision;
      }
      if (reportRevision != null && _reportedRevision != reportRevision) {
        _reportedRevision = reportRevision;
        onFailure(reportRevision, end.error);
      }
    }
  }

  void dispose() {
    _target = null;
    _pendingRevision = null;
    _ignoreEntryId = null;
    _poll?.cancel();
    _poll = null;
    final client = _client;
    _client = nullptr;
    if (client != nullptr) _mpv.mpv_destroy(client);
  }
}
