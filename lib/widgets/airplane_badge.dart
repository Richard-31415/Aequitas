import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

/// AppBar action badge showing offline (airplane) vs. online state.
///
/// Shows ✈ (green) when ALL connectivity types report disconnected — i.e., the
/// device is in airplane mode or has no network. Shows a wifi/signal icon (grey)
/// when any connectivity type is active.
///
/// Uses [connectivity_plus] `onConnectivityChanged` stream (v6.x API, which
/// delivers `List<ConnectivityResult>`).
class AirplaneBadge extends StatefulWidget {
  const AirplaneBadge({super.key});

  @override
  State<AirplaneBadge> createState() => _AirplaneBadgeState();
}

class _AirplaneBadgeState extends State<AirplaneBadge> {
  StreamSubscription<List<ConnectivityResult>>? _sub;

  // Start with "unknown" — will resolve on first stream event.
  bool _isOffline = false;

  @override
  void initState() {
    super.initState();
    // Seed the initial state immediately.
    Connectivity().checkConnectivity().then((results) {
      if (!mounted) return;
      setState(() => _isOffline = _allDisconnected(results));
    });
    // Then subscribe to live changes.
    _sub = Connectivity().onConnectivityChanged.listen((results) {
      if (!mounted) return;
      setState(() => _isOffline = _allDisconnected(results));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  // Returns true (show green airplane) only when no actual network-capable
  // interface is present. Bluetooth (e.g. AirPods) is deliberately excluded
  // because it does not provide internet access — showing "online" while
  // Bluetooth is active would mislead asylum advocates relying on offline mode.
  static bool _allDisconnected(List<ConnectivityResult> results) {
    const onlineKinds = {
      ConnectivityResult.wifi,
      ConnectivityResult.mobile,
      ConnectivityResult.ethernet,
      ConnectivityResult.vpn,
    };
    return !results.any(onlineKinds.contains);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Tooltip(
        message: _isOffline ? 'Offline — all data stays on device' : 'Online',
        child: Icon(
          _isOffline ? Icons.airplanemode_active : Icons.signal_cellular_alt,
          color: _isOffline ? Colors.green.shade600 : Colors.grey.shade400,
          size: 22,
        ),
      ),
    );
  }
}
