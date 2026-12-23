import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/models/server_match.dart';

void main() {
  Server server(String id, String url, {bool temporary = false}) =>
      Server(id: id, name: id, url: url, temporary: temporary);

  String? match(List<Server> servers, String url, {String? preferId}) =>
      serverForUrl(servers, Uri.parse(url), preferId: preferId)?.id;

  test('an address belongs to the server with its host and port', () {
    final list = [server('a', 'http://pc:1'), server('b', 'http://pc:2/')];
    expect(match(list, 'http://pc:2/session/7?x=1'), 'b');
    expect(match(list, 'http://pc:3/'), isNull);
    expect(match(list, 'https://pc:1/'), isNull);
    expect(match(list, 'http://other:1/'), isNull);
  });

  test('on one host and port the best fitting path wins', () {
    final list = [
      server('root', 'http://gp:1/'),
      server('pc1', 'http://gp:1/pc/1/dsh/'),
      server('pc12', 'http://gp:1/pc/12/dsh'),
    ];
    expect(match(list, 'http://gp:1/pc/1/dsh/?a=b'), 'pc1');
    expect(match(list, 'http://gp:1/pc/12/dsh/x'), 'pc12');
    expect(match(list, 'http://gp:1/pc/1'), 'root');
  });

  test('the shown server wins a tie; tabs never count', () {
    final list = [
      server('tab', 'http://pc:1', temporary: true),
      server('a', 'http://pc:1'),
      server('b', 'http://pc:1'),
    ];
    expect(match(list, 'http://pc:1/x'), 'a');
    expect(match(list, 'http://pc:1/x', preferId: 'b'), 'b');
  });

  test('a server address is recognized with and without the last slash', () {
    final s = server('a', 'http://pc:1');
    expect(isServerAddress(s, Uri.parse('http://pc:1/')), isTrue);
    expect(isServerAddress(s, Uri.parse('http://pc:1/x')), isFalse);
    expect(isServerAddress(s, Uri.parse('http://pc:1/?a=1')), isFalse);
    expect(isServerAddress(s, Uri.parse('http://pc:1/#a')), isFalse);
  });

  test("a PC's terminal has GoProxy's address, but is not GoProxy's page", () {
    const shell = Server(
      id: 't',
      name: 't',
      url: 'http://gp:1/',
      type: ServerType.terminal,
    );
    expect(match([shell], 'http://gp:1/'), isNull);
    expect(
      match([shell, server('web', 'http://gp:1/')], 'http://gp:1/'),
      'web',
    );
  });
}
