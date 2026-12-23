import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/utils/urls.dart';

void main() {
  group('normalizeUrl', () {
    test('accepts bare hosts and adds http://', () {
      expect(normalizeUrl('example.com'), 'http://example.com');
      expect(normalizeUrl('  example.com/path  '), 'http://example.com/path');
    });

    test('keeps explicit schemes', () {
      expect(normalizeUrl('http://a.b'), 'http://a.b');
      expect(normalizeUrl('https://a.b/x'), 'https://a.b/x');
    });

    test('rejects empty and invalid input', () {
      expect(normalizeUrl(''), isNull);
      expect(normalizeUrl('   '), isNull);
      expect(normalizeUrl('not a url'), isNull);
      expect(normalizeUrl('ftp://a.b'), isNull);
    });

    test('rejects non-browsable colon schemes instead of mangling them', () {
      // Regression: these used to become http://mailto:x@y / http://tel:+123.
      expect(normalizeUrl('mailto:x@y'), isNull);
      expect(normalizeUrl('tel:+123'), isNull);
      expect(normalizeUrl('javascript:alert(1)'), isNull);
    });

    test('keeps host:port inputs', () {
      expect(normalizeUrl('localhost:8080'), 'http://localhost:8080');
      expect(normalizeUrl('example.com:8080/x'), 'http://example.com:8080/x');
    });
  });

  test('normalizeUrl rejects ports that do not exist', () {
    expect(normalizeUrl('pc:99999'), isNull);
    expect(normalizeUrl('pc:0'), isNull);
    expect(normalizeUrl('pc:65535'), 'http://pc:65535');
    expect(normalizeUrl('pc:'), 'http://pc');
  });

  group('isExternalUrl', () {
    final origin = Uri.parse('http://192.168.5.138:4096');

    test('same origin is internal', () {
      expect(
        isExternalUrl(origin, Uri.parse('http://192.168.5.138:4096/x')),
        isFalse,
      );
      expect(
        isExternalUrl(origin, Uri.parse('http://192.168.5.138:4096/')),
        isFalse,
      );
    });

    test('different host, port or scheme is external', () {
      expect(isExternalUrl(origin, Uri.parse('https://github.com/a')), isTrue);
      expect(
        isExternalUrl(origin, Uri.parse('http://192.168.5.138:8080/x')),
        isTrue,
      );
      expect(
        isExternalUrl(origin, Uri.parse('https://192.168.5.138:4096/x')),
        isTrue,
      );
    });

    test('non-http schemes are never intercepted', () {
      expect(isExternalUrl(origin, Uri.parse('mailto:a@b.c')), isFalse);
      expect(isExternalUrl(origin, Uri.parse('tel:+123')), isFalse);
    });
  });

  group('displayNameForUrl', () {
    test('uses the host without www', () {
      expect(displayNameForUrl('http://192.168.5.138:8080'), '192.168.5.138');
      expect(displayNameForUrl('https://www.example.com/x'), 'example.com');
      expect(displayNameForUrl('garbage'), 'garbage');
    });
  });
}
