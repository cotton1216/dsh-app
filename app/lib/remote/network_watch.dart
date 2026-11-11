import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dsh_remote/dsh_remote.dart' show RelayTrace;
import 'package:flutter/widgets.dart';

/// Moments worth re-checking remote links: the network changed (Wi-Fi ↔
/// cellular, VPN up/down) or the app came back to the foreground, where
/// Android may have frozen sockets for a while.
///
/// Emits nothing for the initial connectivity state.
Stream<void> networkKicks() {
  late final StreamController<void> controller;
  StreamSubscription<List<ConnectivityResult>>? connectivity;
  AppLifecycleListener? lifecycle;
  List<ConnectivityResult>? last;

  controller = StreamController<void>.broadcast(
    onListen: () {
      try {
        connectivity = Connectivity().onConnectivityChanged.listen((results) {
          final previous = last;
          last = results;
          if (previous == null) {
            // Swallowed on purpose (it is only the current state), but worth a
            // line: a missing first event looks like "no kick arrived".
            RelayTrace.note('net.first', '$results (no kick)');
            return;
          }
          // Coming back online, or switching networks: either way sockets that
          // were bound to the old interface are dead.
          if (!results.contains(ConnectivityResult.none)) {
            RelayTrace.note('net.switch', '${previous.join('+')} -> ${results.join('+')}');
            controller.add(null);
          } else {
            RelayTrace.note('net.lost', '$results');
          }
        }, onError: (_) {});
      } catch (_) {
        // No plugin (tests, desktop without NetworkManager): resume-only.
        RelayTrace.note('net.unavailable', 'no connectivity plugin');
      }
      lifecycle = AppLifecycleListener(
        onResume: () {
          // A backgrounded process may have had its sockets frozen or torn down
          // without the Dart side ever seeing a close event, so a resume is also
          // a "re-check now" moment — the same treatment a network switch gets.
          RelayTrace.note('net.resume', 'app came back to the foreground');
          controller.add(null);
        },
      );
    },
    onCancel: () {
      unawaited(connectivity?.cancel());
      lifecycle?.dispose();
      connectivity = null;
      lifecycle = null;
      last = null;
    },
  );
  return controller.stream;
}
