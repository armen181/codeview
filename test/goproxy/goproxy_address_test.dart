import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_address.dart';

void main() {
  test('a bare host gets http, the admin port and the proxy port', () {
    final a = parseGoProxyAddress('192.168.1.20')!;
    expect(a.adminUrl, 'http://192.168.1.20:4881');
    expect(a.proxyUrl, 'http://192.168.1.20:4880');
  });

  test('either port may be typed; the other one is derived', () {
    expect(
      parseGoProxyAddress('http://box.lan:4881')!.proxyUrl,
      'http://box.lan:4880',
    );
    final fromProxy = parseGoProxyAddress('box.lan:4880')!;
    expect(fromProxy.adminUrl, 'http://box.lan:4881');
    expect(fromProxy.proxyUrl, 'http://box.lan:4880');
  });

  test('a custom admin port keeps the default proxy port', () {
    final a = parseGoProxyAddress('https://gp.home:9443/')!;
    expect(a.adminUrl, 'https://gp.home:9443');
    expect(a.proxyUrl, 'https://gp.home:4880');
  });

  test('paths and spaces are dropped; junk is rejected', () {
    expect(
      parseGoProxyAddress('  http://10.0.0.5:4881/#/stats ')!.adminUrl,
      'http://10.0.0.5:4881',
    );
    expect(parseGoProxyAddress(''), isNull);
    expect(parseGoProxyAddress('ftp://x'), isNull);
    expect(parseGoProxyAddress('http://'), isNull);
  });
}
