import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/utils/tls_trust.dart';

void main() {
  group('isPrivateNetworkHost', () {
    test('LAN, loopback, link-local and Tailscale/CGNAT addresses', () {
      for (final host in [
        '10.0.0.5',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.1.10',
        '127.0.0.1',
        '169.254.1.1',
        '100.64.0.1',
        '100.127.255.255',
        '::1',
        '[::1]',
        'fd12:3456::1',
        'fe80::1',
      ]) {
        expect(isPrivateNetworkHost(host), isTrue, reason: host);
      }
    });

    test('local names: localhost, single labels, LAN suffixes', () {
      for (final host in [
        'localhost',
        'nas',
        'NAS.local',
        'box.lan',
        'router.home',
        'svc.internal',
        'x.home.arpa',
        'pi.localdomain',
      ]) {
        expect(isPrivateNetworkHost(host), isTrue, reason: host);
      }
    });

    test('public addresses and names are never private', () {
      for (final host in [
        '8.8.8.8',
        '172.32.0.1',
        '100.128.0.1',
        '192.169.1.1',
        '2001:4860::8888',
        'api.openai.com',
        'api.anthropic.com',
        'example.com',
        'localhost.evil.com',
        '',
      ]) {
        expect(isPrivateNetworkHost(host), isFalse, reason: host);
      }
    });
  });

  group('allowUntrustedCertificate', () {
    test('LAN hosts always; public hosts only when they are the configured '
        'server', () {
      expect(allowUntrustedCertificate(host: '192.168.1.10'), isTrue);
      expect(allowUntrustedCertificate(host: 'example.com'), isFalse);
      expect(
        allowUntrustedCertificate(
          host: 'Code.Example.com',
          configuredHost: 'code.example.com',
        ),
        isTrue,
      );
      expect(
        allowUntrustedCertificate(
          host: 'cdn.example.net',
          configuredHost: 'code.example.com',
        ),
        isFalse,
      );
    });
  });
}
