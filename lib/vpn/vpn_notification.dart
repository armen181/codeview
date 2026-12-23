import 'package:flutter/services.dart';

/// Platform channel for actions on the VPN's notification (MainActivity /
/// VpnNotificationActions.kt).
const MethodChannel kVpnNotificationChannel = MethodChannel(
  'codeview/vpn-notification',
);

/// What the Android side reports about the VPN:
///
/// * Disconnect on the VPN engine's own notification (the one with the
///   speed; VpnDisconnectActivity) — it switches the VPN off exactly like
///   the drawer switch: a user decision, so auto-reconnect stays off.
/// * A no to Android's "allow this VPN?" question (MainActivity) — the
///   engine's plugin says nothing about it.
class VpnNotificationActions {
  const VpnNotificationActions([this.channel = kVpnNotificationChannel]);

  final MethodChannel channel;

  void listen({
    required VoidCallback onDisconnect,
    required VoidCallback onPermissionDenied,
  }) => channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'disconnect':
        onDisconnect();
      case 'permissionDenied':
        onPermissionDenied();
    }
  });

  /// Stops listening (the screen that handled Disconnect is gone).
  void clearHandler() => channel.setMethodCallHandler(null);
}
