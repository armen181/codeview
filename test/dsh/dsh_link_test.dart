import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/dsh/dsh_link.dart';

void main() {
  group('parseDshLoginLink', () {
    test('parses a login link', () {
      final link = parseDshLoginLink('  http://192.0.2.5:3080/?token=abc  ');
      expect(link, isNotNull);
      expect(link!.queryParameters['token'], 'abc');
      expect(dshServerBase(link), 'http://192.0.2.5:3080/');
    });

    test('rejects links without exactly one non-empty token', () {
      expect(parseDshLoginLink('http://192.0.2.5:3080/'), isNull);
      expect(parseDshLoginLink('http://192.0.2.5:3080/?token='), isNull);
      expect(parseDshLoginLink('http://h:3080/?token=a&token=b'), isNull);
    });

    test('rejects other schemes and missing hosts', () {
      expect(parseDshLoginLink('ftp://192.0.2.5:3080/?token=abc'), isNull);
      expect(parseDshLoginLink('http:///?token=abc'), isNull);
      expect(parseDshLoginLink('not a link'), isNull);
    });
  });

  test('dshServerBase keeps the default port and brackets IPv6', () {
    expect(
      dshServerBase(Uri.parse('http://pc.lan/?token=a')),
      'http://pc.lan:80/',
    );
    expect(
      dshServerBase(Uri.parse('http://[fd00::5]:3080/?token=a')),
      'http://[fd00::5]:3080/',
    );
  });

  test("a link through GoProxy keeps the PC's path", () {
    final link = parseDshLoginLink(
      'http://192.0.2.1:4883/pc/m%201/dsh/?gp_ticket=abc',
    )!;
    expect(dshServerBase(link), 'http://192.0.2.1:4883/pc/m%201/dsh/');
    expect(isDshThroughGoProxy(dshServerBase(link)), isTrue);
    expect(isDshThroughGoProxy('http://192.0.2.5:3080/'), isFalse);
    expect(sameDshOrigin('http://192.0.2.1:4883/pc/m%201/dsh/', link), isTrue);
    expect(sameDshOrigin('http://192.0.2.1:4883/pc/m2/dsh/', link), isFalse);
    expect(sameDshOrigin('http://192.0.2.1:4883/', link), isFalse);
    expect(
      parseDshLoginLink('http://192.0.2.1:4883/pc/m1/dsh/?gp_ticket='),
      isNull,
    );
    expect(parseDshLoginLink('http://h:1/?token=a&gp_ticket=b'), isNull);
  });

  test('sameDshOrigin compares scheme, host and port', () {
    final link = Uri.parse('http://192.0.2.5:3080/?token=t');
    expect(sameDshOrigin('http://192.0.2.5:3080/', link), isTrue);
    expect(sameDshOrigin('http://192.0.2.5:3080', link), isTrue);
    expect(sameDshOrigin('http://192.0.2.5:3081/', link), isFalse);
    expect(sameDshOrigin('http://pc.lan:3080/', link), isFalse);
    expect(sameDshOrigin('https://192.0.2.5:3080/', link), isFalse);
  });
}
