import 'package:flutter/services.dart';

/// Ends codeview's process and starts it again (native: RestartActivity).
/// The only way to drop webview connections stuck after a VPN connect —
/// see `lib/vpn/stuck_pages.dart`. The VPN, which runs inside the app,
/// reconnects at the start when it is switched on.
Future<void> restartApp() async {
  try {
    await const MethodChannel('codeview/app').invokeMethod<void>('restart');
  } on PlatformException {
    // Not restarted: the stuck connections clear by themselves in ~2 min.
  } on MissingPluginException {
    // Tests / other platforms.
  }
}
