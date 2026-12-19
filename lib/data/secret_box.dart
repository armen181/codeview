import 'package:flutter/services.dart';

/// Encrypts small secrets with an AES-256-GCM key held by the Android
/// Keystore (native side: SecretBox.kt). The key never leaves the device's
/// keystore and is not part of backups, so sealed text copied off the
/// phone (or restored onto another one) cannot be opened.
class SecretBox {
  const SecretBox([this._channel = const MethodChannel('codeview/secrets')]);

  final MethodChannel _channel;

  /// [text] encrypted (base64), or null when the keystore is unavailable.
  Future<String?> seal(String text) => _call('seal', text);

  /// The text [sealed] holds, or null when it cannot be decrypted (other
  /// device, key gone, damaged).
  Future<String?> open(String sealed) => _call('open', sealed);

  Future<String?> _call(String method, String value) async {
    try {
      return await _channel.invokeMethod<String>(method, value);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
