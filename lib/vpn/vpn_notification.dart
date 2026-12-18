import 'package:flutter/services.dart';

/// Platform channel for actions on the VPN's notification (MainActivity /
/// VpnNotificationActions.kt).
const MethodChannel kVpnNotificationChannel = MethodChannel(
  'codeview/vpn-notification',
);

/// Actions from the VPN engine's own notification (the one with the
/// speed). Its Disconnect is routed into the app (Android side:
/// VpnDisconnectActivity) so it switches the VPN off exactly like the
/// drawer switch — a user decision, so auto-reconnect stays off.
class VpnNotificationActions {
  const VpnNotificationActions([this.channel = kVpnNotificationChannel]);

  final MethodChannel channel;

  /// Disconnect was tapped on the VPN notification.
  void onDisconnectRequested(VoidCallback callback) =>
      channel.setMethodCallHandler((call) async {
        if (call.method == 'disconnect') callback();
      });

  /// Stops listening (the screen that handled Disconnect is gone).
  void clearHandler() => channel.setMethodCallHandler(null);
}
