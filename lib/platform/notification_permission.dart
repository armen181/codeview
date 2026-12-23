import 'package:flutter/services.dart';

import 'package:codeview/data/settings_store.dart';

/// Android 13 and newer show no notification before the user allowed it:
/// neither the VPN's (its speed, Disconnect) nor the one of a terminal that
/// stays open. Asked ONCE, when the first of them is there; after a no it is
/// for the user to change it in Android's settings.
Future<void> askForNotifications(SettingsStore store) async {
  if (await store.loadNotificationsAsked()) return;
  await store.setNotificationsAsked();
  try {
    await const MethodChannel(
      'codeview/app',
    ).invokeMethod<void>('askForNotifications');
  } on PlatformException {
    // Not asked: the VPN and the terminal work without it.
  } on MissingPluginException {
    // Tests / other platforms.
  }
}
