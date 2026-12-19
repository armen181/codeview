import 'package:codeview/data/secret_box.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';

/// GoProxy's admin password kept on the phone, encrypted with the Android
/// Keystore ([SecretBox]): only the sealed text is stored in the settings.
/// Without a working keystore nothing is stored — never plain text.
class SealedGoProxyPasswordVault implements GoProxyPasswordVault {
  SealedGoProxyPasswordVault({
    required this.store,
    this.box = const SecretBox(),
  });

  final SettingsStore store;
  final SecretBox box;

  @override
  Future<bool> has() async => (await store.loadGoProxyPasswordSealed()) != null;

  @override
  Future<String?> read() async {
    final sealed = await store.loadGoProxyPasswordSealed();
    if (sealed == null) return null;
    final password = await box.open(sealed);
    if (password == null) await clear();
    return password;
  }

  @override
  Future<void> write(String password) async {
    final sealed = await box.seal(password);
    if (sealed == null) {
      await clear();
      return;
    }
    await store.setGoProxyPasswordSealed(sealed);
  }

  @override
  Future<void> clear() => store.setGoProxyPasswordSealed(null);
}
