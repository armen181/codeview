import 'package:flutter/services.dart';

/// Platform channel for screen-awake control (MainActivity).
const MethodChannel kScreenAwakeChannel = MethodChannel('codeview/display');

/// Keeps the screen from turning off by itself while the app is visible.
///
/// Backed by Android's FLAG_KEEP_SCREEN_ON on the activity window, which
/// only applies while the window is on screen: once the app is closed or
/// moved to the background, the device sleeps normally again — no
/// wakelock, no permission, no dependency.
class ScreenAwake {
  const ScreenAwake([this.channel = kScreenAwakeChannel]);

  final MethodChannel channel;

  Future<void> setKeepScreenOn(bool on) async {
    try {
      await channel.invokeMethod<void>('setKeepScreenOn', on);
    } catch (_) {
      // No platform side (tests, other platforms): nothing to keep awake.
    }
  }
}
