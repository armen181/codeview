import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/vpn_profile.dart';

void main() {
  test('server and port come from the first remote line', () {
    final p = VpnProfile.parse(
      'client\n# remote old.example 1\n  remote vpn.example.net 1195 udp\n'
      'remote backup.example.net 443 tcp\n',
    );
    expect(p.isValid, isTrue);
    expect(p.server, 'vpn.example.net:1195');
    expect(p.host, 'vpn.example.net');
  });

  test('a remote without a port, and one inside a connection block', () {
    expect(
      VpnProfile.parse('remote vpn.example.net').server,
      'vpn.example.net',
    );
    expect(
      VpnProfile.parse(
        '<connection>\r\nremote 192.0.2.7 1194\r\n</connection>\r\n',
      ).server,
      '192.0.2.7:1194',
    );
  });

  test('a file without a server is no profile', () {
    for (final text in [
      '',
      'hello',
      'remote',
      '{"remote": "x"}',
      'remote-cert-tls server',
    ]) {
      expect(VpnProfile.parse(text).isValid, isFalse, reason: text);
    }
  });

  test('a login is needed for auth-user-pass, unless it is in the file', () {
    expect(VpnProfile.parse('remote a\nauth-user-pass\n').needsLogin, isTrue);
    expect(VpnProfile.parse('remote a\ncert x\n').needsLogin, isFalse);
    expect(
      VpnProfile.parse(
        'remote a\n<auth-user-pass>\nuser\npass\n</auth-user-pass>\n',
      ).needsLogin,
      isFalse,
    );
  });

  test('the display name is the file name without .ovpn', () {
    expect(vpnProfileName('home-router.ovpn'), 'home-router');
    expect(vpnProfileName('Home.OVPN'), 'Home');
    expect(vpnProfileName('primary:Download/home.ovpn'), 'home');
    expect(vpnProfileName('.ovpn'), 'VPN');
    expect(vpnProfileName(''), 'VPN');
  });
}
