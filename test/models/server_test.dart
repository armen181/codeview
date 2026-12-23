import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';

void main() {
  test('create generates a non-empty id and trims fields', () {
    final s = Server.create(name: '  DSH  ', url: '  http://host:3080  ');
    expect(s.id, isNotEmpty);
    expect(s.name, 'DSH');
    expect(s.url, 'http://host:3080');
    expect(s.type, ServerType.opencode);
  });

  test('create normalizes an empty password to null', () {
    final s = Server.create(
      name: 'OpenCode',
      url: 'http://host:4096',
      password: '',
    );
    expect(s.password, isNull);
  });

  test('json round-trip preserves all fields', () {
    final s = Server(id: '1', name: 'OpenCode', url: 'http://host:58627');
    expect(Server.fromJson(s.toJson()), s);
  });

  test('dsh round-trips', () {
    final dsh = Server.create(
      name: 'D',
      url: 'http://192.0.2.5:3080/',
      type: ServerType.dsh,
    );
    expect(Server.fromJson(dsh.toJson()), dsh);
    expect(dsh.toJson()['type'], 'dsh');
    expect(dsh.password, isNull);
  });

  test('kimi entries load as plain web pages', () {
    final old = Server.fromJson({
      'id': '1',
      'name': 'K',
      'url': 'http://x:58627',
      'type': 'kimi',
      'token': 't',
    });
    expect(old.type, ServerType.web);
    expect(old.toJson().containsKey('token'), isFalse);
  });

  test('json round-trip preserves type and password', () {
    final opencode = Server(
      id: '2',
      name: 'OpenCode',
      url: 'http://host:4096',
      type: ServerType.opencode,
      password: 'Test-pass-12',
    );
    expect(Server.fromJson(opencode.toJson()), opencode);
    expect(Server.fromJson(opencode.toJson()).password, 'Test-pass-12');
  });

  test('old json without type migrates to opencode, username dropped', () {
    final legacy = Server.fromJson({
      'id': '3',
      'name': 'OpenCode',
      'url': 'http://host:4096',
      'username': 'opencode',
      'password': 'secret',
    });
    expect(legacy.type, ServerType.opencode);
    expect(legacy.password, 'secret');
    expect(legacy.zoomPortrait, 100);
    expect(legacy.zoomLandscape, 100);
  });

  test('zoomPortrait/zoomLandscape round-trip and clamp to 50-200', () {
    final s = Server(
      id: '4',
      name: 'DSH',
      url: 'http://h:1',
      type: ServerType.dsh,
      zoomPortrait: 125,
      zoomLandscape: 150,
    );
    final json = s.toJson();
    expect(json['zoomPortrait'], 125);
    expect(json['zoomLandscape'], 150);
    final restored = Server.fromJson(json);
    expect(restored.zoomPortrait, 125);
    expect(restored.zoomLandscape, 150);

    final clamped = Server.fromJson({
      'id': '5',
      'name': 'X',
      'url': 'http://h:2',
      'zoomPortrait': 999,
      'zoomLandscape': 10,
    });
    expect(clamped.zoomPortrait, 200);
    expect(clamped.zoomLandscape, 50);
  });

  test('legacy zoomPercent migrates to both orientations', () {
    final legacy = Server.fromJson({
      'id': '6',
      'name': 'X',
      'url': 'http://h:3',
      'zoomPercent': 120,
    });
    expect(legacy.zoomPortrait, 120);
    expect(legacy.zoomLandscape, 120);

    // Newer per-orientation values win over the legacy field.
    final mixed = Server.fromJson({
      'id': '7',
      'name': 'Y',
      'url': 'http://h:4',
      'zoomPercent': 120,
      'zoomPortrait': 110,
    });
    expect(mixed.zoomPortrait, 110);
    expect(mixed.zoomLandscape, 120);
  });

  test('copyWith updates each orientation independently', () {
    final s = Server(id: '1', name: 'OpenCode', url: 'http://a:1');
    expect(s.copyWith(zoomPortrait: 150).zoomPortrait, 150);
    expect(s.copyWith(zoomPortrait: 150).zoomLandscape, 100);
    expect(s.zoomPortrait, 100);
  });

  test('pcMode round-trips and copyWith updates it', () {
    final s = Server(id: '6', name: 'OpenCode', url: 'http://h:1');
    expect(s.pcMode, isFalse);
    final on = s.copyWith(pcMode: true);
    expect(on.pcMode, isTrue);
    expect(Server.fromJson(on.toJson()).pcMode, isTrue);
    expect(Server.fromJson(s.toJson()).pcMode, isFalse);
  });

  test('copyWith replaces name and url but keeps id, type and credentials', () {
    final s = Server(
      id: '1',
      name: 'VS Code',
      url: 'http://a:1',
      type: ServerType.vscode,
      password: 'p',
    );
    final s2 = s.copyWith(name: 'OpenCode', url: 'http://b:2');
    expect(s2.id, '1');
    expect(s2.name, 'OpenCode');
    expect(s2.url, 'http://b:2');
    expect(s2.type, ServerType.vscode);
    expect(s2.password, 'p');
  });

  test('copyWith updates the opencode password (manual login save-back)', () {
    final s = Server(
      id: '1',
      name: 'OpenCode',
      url: 'http://a:1',
      type: ServerType.opencode,
      password: 'old',
    );
    final s2 = s.copyWith(password: 'Test-pass-12');
    expect(s2.password, 'Test-pass-12');
    expect(s2.id, '1');
    // The change round-trips through JSON (persisted to the store).
    expect(Server.fromJson(s2.toJson()).password, 'Test-pass-12');
    // The original server is untouched.
    expect(s.password, 'old');
  });

  test('vscode json round-trip preserves type and password', () {
    final vscode = Server(
      id: '10',
      name: 'VS Code',
      url: 'https://192.168.5.100:8080',
      type: ServerType.vscode,
      password: 'Test-pass-12',
    );
    expect(Server.fromJson(vscode.toJson()), vscode);
    expect(Server.fromJson(vscode.toJson()).type, ServerType.vscode);
    expect(Server.fromJson(vscode.toJson()).password, 'Test-pass-12');
  });

  test('temporary tabs round-trip and survive copyWith', () {
    final s = Server(
      id: '9',
      name: 'My site',
      url: 'http://192.168.5.138:8080',
      type: ServerType.web,
      temporary: true,
    );
    expect(s.temporary, isTrue);
    expect(Server.fromJson(s.toJson()).temporary, isTrue);
    expect(Server.fromJson(s.toJson()).type, ServerType.web);
    // copyWith keeps the temporary flag (URL edits of a temp tab must not
    // silently turn it into a configured server).
    expect(s.copyWith(zoomPortrait: 150).temporary, isTrue);
  });

  test('a terminal is saved as one', () {
    const s = Server(
      id: 'goproxy-terminal-m1',
      name: 'Office · Terminal',
      url: 'http://gp:4881',
      type: ServerType.terminal,
    );
    expect(s.toJson()['type'], 'terminal');
    expect(Server.fromJson(s.toJson()), s);
    expect(Server.fromJson(s.toJson()).type, ServerType.terminal);
  });

  test('a terminal an older codeview saved as opencode is one again', () {
    final read = Server.fromJson(const {
      'id': 'goproxy-terminal-m1',
      'name': 'Mine',
      'url': 'http://gp:4881',
      'type': 'opencode',
    });
    expect(read.type, ServerType.terminal);
    expect(read.name, 'Mine');
  });
}
