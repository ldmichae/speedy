import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'ble_transport.dart';

/// Runs one scan at a time and stops it after [timeout].
class DeviceScanner {
  DeviceScanner(this._transport,
      {this.timeout = const Duration(seconds: 15), this.web = kIsWeb});

  final BleTransport _transport;
  final Duration timeout;

  /// On web the browser's picker already was the user's choice.
  final bool web;
  StreamSubscription<BleScanResult>? _sub;
  Timer? _timer;

  /// Call straight from a button press: on web the browser's device picker
  /// only opens while the click's user gesture is still active, so there must
  /// be no awaits before startScan.
  ///
  /// [onFound] gets every device found so far, each once. On web the device
  /// picked goes straight to [onPicked] as well.
  Future<void> start({
    required List<String> services,
    required void Function(List<BleScanResult> found) onFound,
    required void Function(BleScanResult) onPicked,
    required void Function() onTimeout,
  }) async {
    _sub?.cancel();
    final found = <BleScanResult>[];
    _sub = _transport.scanResults.listen((r) {
      if (found.any((x) => x.id == r.id)) return;
      found.add(r);
      onFound(List.unmodifiable(found));
      if (web) onPicked(r);
    });
    await _transport.startScan(services: services);
    _timer?.cancel();
    _timer = Timer(timeout, onTimeout);
  }

  Future<void> stop() async {
    cancel();
    try {
      await _transport.stopScan();
    } catch (_) {}
  }

  /// Drops listeners without touching the radio (for disposal).
  void cancel() {
    _timer?.cancel();
    _sub?.cancel();
    _sub = null;
  }
}
