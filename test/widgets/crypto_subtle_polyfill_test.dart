import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/crypto_subtle_polyfill.dart';

void main() {
  test('polyfill guards against an existing crypto.subtle', () {
    expect(
      kCryptoSubtleSha256Polyfill,
      contains('typeof window.crypto.subtle.digest'),
    );
    expect(kCryptoSubtleSha256Polyfill, contains("'function'"));
    expect(kCryptoSubtleSha256Polyfill, contains('return;'));
  });

  test('polyfill overrides crypto.subtle via defineProperty', () {
    expect(kCryptoSubtleSha256Polyfill, contains('defineProperty'));
    expect(kCryptoSubtleSha256Polyfill, contains("'subtle'"));
  });

  test('polyfill implements SHA-256 digest returning a Promise', () {
    expect(kCryptoSubtleSha256Polyfill, contains('Promise.resolve'));
    expect(kCryptoSubtleSha256Polyfill, contains('digest: function'));
    expect(kCryptoSubtleSha256Polyfill, contains('sha256'));
  });
}
