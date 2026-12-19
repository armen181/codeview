import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/secret_box.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_password_vault.dart';

/// Stands in for the Android Keystore cipher.
class _FakeBox implements SecretBox {
  bool works = true;
  bool keyLost = false;

  @override
  Future<String?> seal(String text) async =>
      works ? 'sealed:${text.split('').reversed.join()}' : null;

  @override
  Future<String?> open(String sealed) async {
    if (keyLost || !sealed.startsWith('sealed:')) return null;
    return sealed.substring(7).split('').reversed.join();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeBox box;
  late SealedGoProxyPasswordVault vault;

  Future<List<Object?>> allPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getKeys().map(prefs.get).toList();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    box = _FakeBox();
    vault = SealedGoProxyPasswordVault(store: SettingsStore(), box: box);
  });

  test('keeps only the sealed text, and reads the password back', () async {
    expect(await vault.has(), isFalse);
    await vault.write('Admin-Pass-1');
    expect(await vault.has(), isTrue);
    expect(await vault.read(), 'Admin-Pass-1');
    final stored = await allPrefs();
    expect(stored, isNot(contains('Admin-Pass-1')));
    expect(stored.whereType<String>().join(), isNot(contains('Admin-Pass')));
  });

  test('stores nothing when it cannot encrypt (no plain-text fallback)', () {
    return () async {
      box.works = false;
      await vault.write('Admin-Pass-1');
      expect(await vault.has(), isFalse);
      expect(await allPrefs(), isEmpty);
    }();
  });

  test('a password that cannot be decrypted any more is dropped', () async {
    // E.g. restored from a backup onto another phone: the Keystore key
    // stayed on the old one.
    await vault.write('Admin-Pass-1');
    box.keyLost = true;
    expect(await vault.read(), isNull);
    expect(await vault.has(), isFalse);
  });

  test('clear forgets it', () async {
    await vault.write('Admin-Pass-1');
    await vault.clear();
    expect(await vault.has(), isFalse);
    expect(await vault.read(), isNull);
  });
}
