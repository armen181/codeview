import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/vpn_notification.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> androidSays(String method) => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .handlePlatformMessage(
        kVpnNotificationChannel.name,
        kVpnNotificationChannel.codec.encodeMethodCall(MethodCall(method)),
        (_) {},
      );

  test("the notification's Disconnect and a refused permission reach the "
      'app', () async {
    final events = <String>[];
    const VpnNotificationActions().listen(
      onDisconnect: () => events.add('disconnect'),
      onPermissionDenied: () => events.add('denied'),
    );
    await androidSays('disconnect');
    expect(events, ['disconnect']);
    await androidSays('permissionDenied');
    expect(events, ['disconnect', 'denied']);
    await androidSays('something newer');
    expect(events, ['disconnect', 'denied']);
    const VpnNotificationActions().clearHandler();
  });
}
