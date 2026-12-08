import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';

export 'package:simple_live_app/modules/live_room/player/player_profile.dart'
    show NetworkClass;

enum NetworkTransition {
  reconnected,
  switchedToCellular,
  switchedToWifi,
  lost,
}

class NetworkStatusService extends GetxService {
  NetworkStatusService({
    Stream<List<ConnectivityResult>>? connectivityStream,
    Future<List<ConnectivityResult>> Function()? checkConnectivity,
    this.debounceDuration = const Duration(milliseconds: 400),
  })  : _streamOverride = connectivityStream,
        _checkOverride = checkConnectivity;

  static NetworkStatusService get instance => Get.find<NetworkStatusService>();

  final Stream<List<ConnectivityResult>>? _streamOverride;
  final Future<List<ConnectivityResult>> Function()? _checkOverride;
  final Duration debounceDuration;

  final RxBool isOffline = false.obs;
  final RxBool isWifi = false.obs;
  final RxBool isCellular = false.obs;
  final Rx<NetworkClass> networkClass = NetworkClass.wifi.obs;

  bool _weakSignal = false;
  int _consecutiveProbeFailures = 0;

  final StreamController<NetworkTransition> _transitionController =
      StreamController<NetworkTransition>.broadcast();
  Stream<NetworkTransition> get transitions => _transitionController.stream;

  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _debounceTimer;
  List<ConnectivityResult>? _pendingResults;
  bool _hasBaseline = false;
  bool _closed = false;

  bool get _isFlutterTest => Platform.environment.containsKey('FLUTTER_TEST');

  void _syncNetworkClass() {
    if (_weakSignal) {
      networkClass.value = NetworkClass.weak;
    } else if (isCellular.value && !isWifi.value) {
      networkClass.value = NetworkClass.cellular;
    } else {
      networkClass.value = NetworkClass.wifi;
    }
  }

  /// Records a measured probe RTT so slow/lossy links can switch to weak-network
  /// buffering margins cleanly.
  void recordProbeRtt(Duration rtt) {
    _consecutiveProbeFailures = 0;
    if (rtt > const Duration(milliseconds: 300)) {
      _weakSignal = true;
    } else if (rtt <= const Duration(milliseconds: 200)) {
      _weakSignal = false;
    }
    _syncNetworkClass();
  }

  void recordProbeFailure() {
    _consecutiveProbeFailures++;
    if (_consecutiveProbeFailures >= 2) {
      _weakSignal = true;
      _syncNetworkClass();
    }
  }

  void clearWeakSignal() {
    _weakSignal = false;
    _consecutiveProbeFailures = 0;
    _syncNetworkClass();
  }

  @override
  void onInit() {
    super.onInit();
    unawaited(initialize());
  }

  Future<void> initialize() async {
    if (_closed) return;
    if (_isFlutterTest && _streamOverride == null && _checkOverride == null) {
      return;
    }
    try {
      final connectivity = Connectivity();
      final initial = await (_checkOverride?.call() ??
          connectivity
              .checkConnectivity()
              .timeout(const Duration(seconds: 2)));
      if (!_closed) {
        _applyResults(initial, emitTransitions: false);
      }
      final stream = _streamOverride ?? connectivity.onConnectivityChanged;
      _subscription ??= stream.listen(
        _onConnectivityChanged,
        onError: (Object _) {},
      );
    } catch (_) {
      // Fall back to online defaults when plugin channel is unavailable.
    }
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    if (_closed) return;
    _pendingResults = results;
    if (debounceDuration <= Duration.zero) {
      final pending = _pendingResults;
      _pendingResults = null;
      if (pending != null) _applyResults(pending, emitTransitions: true);
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      _debounceTimer = null;
      final pending = _pendingResults;
      _pendingResults = null;
      if (!_closed && pending != null) {
        _applyResults(pending, emitTransitions: true);
      }
    });
  }

  @visibleForTesting
  void handleResultsForTest(List<ConnectivityResult> results) =>
      _applyResults(results, emitTransitions: true);

  void _applyResults(
    List<ConnectivityResult> results, {
    required bool emitTransitions,
  }) {
    final offlineNow =
        results.isEmpty || results.every((r) => r == ConnectivityResult.none);
    final wifiNow = !offlineNow &&
        (results.contains(ConnectivityResult.wifi) ||
            results.contains(ConnectivityResult.ethernet));
    final cellularNow =
        !offlineNow && results.contains(ConnectivityResult.mobile) && !wifiNow;

    final wasOffline = isOffline.value;
    final wasWifi = isWifi.value;
    final wasCellular = isCellular.value;

    isOffline.value = offlineNow;
    isWifi.value = wifiNow;
    isCellular.value = cellularNow;
    if ((wifiNow && !wasWifi) || (!offlineNow && wasOffline)) {
      _weakSignal = false;
      _consecutiveProbeFailures = 0;
    }
    _syncNetworkClass();

    if (!emitTransitions || !_hasBaseline) {
      _hasBaseline = true;
      return;
    }

    if (offlineNow) {
      if (!wasOffline) {
        _transitionController.add(NetworkTransition.lost);
      }
      return;
    }

    if (wasOffline) {
      _transitionController.add(NetworkTransition.reconnected);
    } else if (cellularNow && !wasCellular) {
      _transitionController.add(NetworkTransition.switchedToCellular);
    }
    if (wifiNow && !wasWifi) {
      _transitionController.add(NetworkTransition.switchedToWifi);
    }
  }

  @override
  void onClose() {
    _closed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_transitionController.close());
    super.onClose();
  }
}
