import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the relay connection alive while the app is in the background.
///
/// Android freezes and eventually kills a backgrounded process, which silently
/// tears the relay socket down — the desktop then lists the phone as offline
/// even though the user only switched apps. Raising a foreground service keeps
/// the process out of that state. iOS has no equivalent (a normal app may not
/// hold a socket open in the background), so there the resume kick in
/// `network_watch.dart` is the whole recovery path.
///
/// Nothing is started until a remote host is actually in use, so a user who
/// never turns remote access on never sees the notification.
class RemoteKeepAlive {
  RemoteKeepAlive({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('dsh/remote');

  final MethodChannel _channel;

  /// Replaced in tests; the real one talks to `RemoteKeepAlivePlugin`.
  static RemoteKeepAlive instance = RemoteKeepAlive();

  bool _wanted = false;
  bool _applied = false;

  /// Whether the platform currently holds the process up.
  bool get applied => _applied;

  /// Ask for the keep-alive. Idempotent: repeated calls only hit the platform
  /// when the desired state actually flips.
  Future<void> acquire() => _set(true);

  /// Drop the keep-alive; safe to call when it was never acquired.
  Future<void> release() => _set(false);

  Future<void> _set(bool wanted) async {
    if (_wanted == wanted) return;
    _wanted = wanted;
    if (!Platform.isAndroid) {
      // Other platforms have nothing to switch; report the desired state so
      // callers can reason about it the same way.
      _applied = wanted;
      return;
    }
    try {
      final running = await _channel.invokeMethod<bool>('keepAlive', {'enabled': wanted});
      _applied = running ?? wanted;
    } on PlatformException catch (error) {
      _applied = false;
      debugPrint('remote keep-alive unavailable: ${error.code} ${error.message}');
    } on MissingPluginException {
      // Older builds and unit tests have no plugin; the connection still works,
      // it simply is not protected in the background.
      _applied = false;
    }
  }
}
