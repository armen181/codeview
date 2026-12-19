import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/models/server.dart';

GpMachine _pc(
  String id,
  String name,
  String host, {
  bool openable = true,
  bool online = true,
  String webHost = '0.0.0.0',
  String opencode = '2.5.3',
}) => GpMachine(
  id: id,
  name: name,
  host: host,
  confirmed: true,
  hostKeyChanged: false,
  online: online,
  connected: true,
  webUiHost: openable ? webHost : '127.0.0.1',
  webUiPort: 49374,
  webUiOn: openable,
  checked: DateTime.utc(2026, 12, 18),
  opencodeVersion: opencode,
);

void main() {
  test('openable PCs become OpenCode servers with their password', () {
    final plan = planPcImport(
      existing: const [],
      machines: [_pc('m1', 'Office PC', '192.168.1.30')],
      passwords: {'m1': 'Abc123'},
    );
    final server = plan.servers.single;
    expect(server.id, 'goproxy-m1');
    expect(server.name, 'Office PC');
    expect(server.url, 'http://192.168.1.30:49374');
    expect(server.type, ServerType.opencode);
    expect(server.password, 'Abc123');
    expect(plan.added, ['Office PC']);
    expect(plan.updated, isEmpty);
  });

  test('a server already at that address is updated, not duplicated', () {
    const mine = Server(
      id: 'manual-1',
      name: 'My office',
      url: 'http://192.168.1.30:49374/',
      password: 'old',
      zoomPortrait: 120,
    );
    final plan = planPcImport(
      existing: const [mine],
      machines: [_pc('m1', 'Office PC', '192.168.1.30')],
      passwords: {'m1': 'new'},
    );
    expect(plan.servers, hasLength(1));
    final s = plan.servers.single;
    expect(s.id, 'manual-1'); // keeps the user's entry
    expect(s.name, 'My office');
    expect(s.zoomPortrait, 120);
    expect(s.password, 'new');
    expect(plan.updated, ['My office']);
  });

  test('a re-import finds its own entry even when the PC moved', () {
    const imported = Server(
      id: 'goproxy-m1',
      name: 'Office PC',
      url: 'http://192.168.1.30:49374',
      password: 'p',
    );
    final plan = planPcImport(
      existing: const [imported],
      machines: [_pc('m1', 'Office PC', '192.168.1.44')],
      passwords: {'m1': 'p'},
    );
    expect(plan.servers.single.url, 'http://192.168.1.44:49374');
    expect(plan.updated, ['Office PC']);
  });

  test('unchanged entries are neither added nor reported as updated', () {
    const imported = Server(
      id: 'goproxy-m1',
      name: 'Office PC',
      url: 'http://192.168.1.30:49374',
      password: 'p',
    );
    final plan = planPcImport(
      existing: const [imported],
      machines: [_pc('m1', 'Office PC', '192.168.1.30')],
      passwords: {'m1': 'p'},
    );
    expect(plan.added, isEmpty);
    expect(plan.updated, isEmpty);
    expect(plan.unchanged, ['Office PC']);
  });

  test('every skipped PC says why; other servers stay untouched', () {
    const other = Server(
      id: 'k',
      name: 'VS Code',
      url: 'http://h:1',
      type: ServerType.vscode,
    );
    final plan = planPcImport(
      existing: const [other],
      machines: [
        _pc('m1', 'Off', '10.0.0.1', online: false, openable: false),
        _pc('m2', 'Local only', '10.0.0.2', openable: false),
        _pc('m3', 'No opencode', '10.0.0.3', opencode: '', openable: false),
        _pc('m4', 'No password', '10.0.0.4'),
      ],
      passwords: const {},
    );
    expect(plan.servers, [other]);
    expect(plan.skipped, {
      'Off': 'offline',
      'Local only': 'web UI not on the local network',
      'No opencode': 'opencode not installed',
      'No password': 'no web UI password set',
    });
  });
}
