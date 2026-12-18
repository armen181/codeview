import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/vpn_notification.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("the VPN notification's Disconnect reaches the app", () async {
    var disconnects = 0;
    const VpnNotificationActions().onDisconnectRequested(() => disconnects++);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          kVpnNotificationChannel.name,
          kVpnNotificationChannel.codec.encodeMethodCall(
            const MethodCall('disconnect'),
          ),
          (_) {},
        );
    expect(disconnects, 1);
    const VpnNotificationActions().clearHandler();
  });
}
