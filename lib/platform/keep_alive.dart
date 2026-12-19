import 'package:flutter/services.dart';

/// Keeps the app running in the background while something that must not
/// be cut off is open (a Remote PC terminal): a foreground service with a
/// quiet, ongoing notification (native: KeepAliveService.kt). Without it,
/// Android may stop a backgrounded app at any time, closing the terminal.
class BackgroundKeepAlive {
  BackgroundKeepAlive([
    this._channel = const MethodChannel('codeview/keepalive'),
  ]);

  static final BackgroundKeepAlive instance = BackgroundKeepAlive();

  final MethodChannel _channel;
  final List<Object> _holds = [];
  final Map<Object, String> _texts = {};

  /// Keeps the app alive, with [text] in the notification, until the
  /// returned function is called (calling it again does nothing).
  VoidCallback hold(String text) {
    final token = Object();
    _holds.add(token);
    _texts[token] = text;
    _update();
    return () {
      if (!_holds.remove(token)) return;
      _texts.remove(token);
      _update();
    };
  }

  void _update() {
    final Future<void> call = switch (_holds.length) {
      0 => _channel.invokeMethod<void>('stop'),
      1 => _channel.invokeMethod<void>('start', _texts[_holds.first]),
      final n => _channel.invokeMethod<void>('start', '$n terminals open'),
    };
    call.catchError((Object _) {});
  }
}
