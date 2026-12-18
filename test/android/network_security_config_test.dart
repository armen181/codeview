import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the HTTPS trust wiring for LAN servers: the manifest must point
/// at the Network Security Config, and the config must trust user
/// certificates (the cert the user installed for desktop Chrome) — that
/// is the only thing that also covers Service Workers, which bypass
/// WebViewClient.onReceivedSslError and therefore the app's accept-all
/// handler. Without it, code-server extension panels (Codex chat, …)
/// fail with "Webpage not available".
void main() {
  test('manifest references the network security config', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(
      manifest,
      contains('android:networkSecurityConfig="@xml/network_security_config"'),
    );
  });

  test('config embeds the LAN CA for Service Worker fetches', () async {
    final config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(config, contains('@raw/codex_lan_ca'));
    expect(
      config,
      contains('<network-security-config>'),
      reason:
          'wrong root tag crashes the app on start '
          '(XmlPullParserException: expected network-security-config)',
    );
    final raw = File('android/app/src/main/res/raw/codex_lan_ca.crt');
    expect(raw.existsSync(), isTrue, reason: 'embedded LAN CA is missing');
    final subject = await Process.run('openssl', [
      'x509',
      '-in',
      raw.path,
      '-noout',
      '-subject',
      '-issuer',
    ]);
    expect(subject.exitCode, 0);
    final names = '${subject.stdout}';
    expect(names, contains('Codex LAN CA'));
    final check = await Process.run('openssl', [
      'x509',
      '-in',
      raw.path,
      '-noout',
      '-checkend',
      '0',
    ]);
    expect(check.exitCode, 0, reason: 'embedded LAN CA is expired');
  });

  test('config trusts system + user certificates, allows cleartext', () {
    final config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(config, contains('<certificates src="system" />'));
    expect(config, contains('<certificates src="user" />'));
    expect(config, contains('cleartextTrafficPermitted="true"'));
  });
}
