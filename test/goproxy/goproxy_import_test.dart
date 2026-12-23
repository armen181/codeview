import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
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
  String dsh = '',
  String dshListen = '',
  bool dshWebOn = false,
  bool dshLocalOnly = false,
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
  dshVersion: dsh,
  dshListen: dshListen,
  dshWebOn: dshWebOn,
  dshLocalOnly: dshLocalOnly,
);

GpMachine _dshPc(
  String id,
  String name,
  String host, {
  String listen = '',
  bool webOn = true,
  bool localOnly = false,
  String opencode = '',
}) => _pc(
  id,
  name,
  host,
  openable: false,
  opencode: opencode,
  dsh: '0.3.0-rc.4',
  // ':' = the web UI does not run.
  dshListen: listen.isEmpty
      ? '$host:3080'
      : listen.replaceAll(RegExp(r'^:$'), ''),
  dshWebOn: webOn,
  dshLocalOnly: localOnly,
);

/// The web UIs of [pcs], whether they can be opened or not.
List<PcImportItem> _webUis(List<GpMachine> pcs) => [
  for (final i in pcImportItems(pcs, const []))
    if (i.kind != PcImportKind.terminal) i,
];

class _DshGoProxy extends GoProxyClient {
  _DshGoProxy(this.pcs) : super(adminUrl: 'http://gp');

  final List<GpMachine> pcs;
  final opened = <String>[];
  GoProxyException? error;
  void Function()? onOpen;

  @override
  Future<List<GpMachine>> machines() async => pcs;

  @override
  Future<String> dshOpen(String id, {String? password}) async {
    if (error != null) throw error!;
    onOpen?.call();
    opened.add('$id $password');
    return 'http://gp:4883/pc/$id/dsh/?gp_ticket=t';
  }
}

void main() {
  test('openable PCs become OpenCode servers with their password', () {
    final plan = planPcImport(
      existing: const [],
      chosen: _webUis([_pc('m1', 'Office PC', '192.168.1.30')]),
      adminUrl: 'http://gp:4881',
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
      chosen: _webUis([_pc('m1', 'Office PC', '192.168.1.30')]),
      adminUrl: 'http://gp:4881',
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
      chosen: _webUis([_pc('m1', 'Office PC', '192.168.1.44')]),
      adminUrl: 'http://gp:4881',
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
      chosen: _webUis([_pc('m1', 'Office PC', '192.168.1.30')]),
      adminUrl: 'http://gp:4881',
      passwords: {'m1': 'p'},
    );
    expect(plan.added, isEmpty);
    expect(plan.updated, isEmpty);
    expect(plan.unchanged, ['Office PC']);
  });

  test('an opencode without a password is skipped, and says so; other servers '
      'stay untouched', () {
    const other = Server(
      id: 'k',
      name: 'VS Code',
      url: 'http://h:1',
      type: ServerType.vscode,
    );
    final plan = planPcImport(
      existing: const [other],
      chosen: _webUis([_pc('m4', 'No password', '10.0.0.4')]),
      adminUrl: 'http://gp:4881',
    );
    expect(plan.servers, [other]);
    expect(plan.skipped, {'No password': 'no web UI password set'});
  });

  group('what there is to choose from', () {
    List<String> offered(List<GpMachine> pcs, [List<Server> have = const []]) =>
        [
          for (final i in pcImportItems(pcs, have))
            '${i.machine.name} ${i.kind.name}'
                '${i.problem.isEmpty ? '' : ': ${i.problem}'}'
                '${i.present ? ' (there)' : ''}',
        ];

    test('each web UI and a terminal, with the reason why not', () {
      expect(
        offered([
          _pc('m1', 'Both', '192.0.2.5', dsh: '0.3', dshListen: '192.0.2.5:1'),
          _pc('m2', 'Local', '192.0.2.6', openable: false),
          _dshPc('m3', 'Off', '192.0.2.7', listen: ':'),
          _pc('m4', 'Bare', '192.0.2.8', opencode: '', openable: false),
        ]),
        [
          'Both opencode',
          'Both dsh',
          'Both terminal',
          'Local opencode: web UI not on the local network',
          'Local terminal',
          'Off dsh: web UI not running',
          'Off terminal',
          'Bare terminal',
        ],
      );
    });

    test('nothing of a PC nobody reaches, and why', () {
      final off = _pc('m1', 'Off', '192.0.2.5', online: false);
      const neu = GpMachine(
        id: 'm2',
        name: 'New',
        host: '192.0.2.6',
        confirmed: true,
        hostKeyChanged: false,
        online: false,
        connected: false,
        webUiHost: '',
        webUiPort: 0,
        webUiOn: false,
        opencodeVersion: '',
      );
      const strange = GpMachine(
        id: 'm3',
        name: 'Strange',
        host: '192.0.2.7',
        confirmed: true,
        hostKeyChanged: true,
        online: true,
        connected: true,
        webUiHost: '0.0.0.0',
        webUiPort: 1,
        webUiOn: true,
        opencodeVersion: '2.5.3',
      );
      expect(offered([off, neu, strange]), isEmpty);
      expect([off, neu, strange].map(pcImportProblem), [
        'offline',
        'never checked',
        'host key not confirmed',
      ]);
    });

    test('what codeview has: by its id, or added by hand at that address', () {
      const servers = [
        Server(id: 'mine', name: 'x', url: 'http://192.0.2.5:49374/'),
        Server(
          id: 'goproxy-dsh-m2',
          name: 'moved',
          url: 'http://192.0.2.99:1/',
          type: ServerType.dsh,
        ),
        Server(
          id: 'goproxy-terminal-m2',
          name: 't',
          url: 'http://old:4881',
          type: ServerType.terminal,
        ),
      ];
      expect(
        offered([
          _pc('m1', 'One', '192.0.2.5'),
          _dshPc('m2', 'Two', '192.0.2.6'),
        ], servers),
        [
          'One opencode (there)',
          'One terminal',
          'Two dsh (there)',
          'Two terminal (there)',
        ],
      );
    });

    test('only opencode, and a DSH behind GoProxy, take its web login', () {
      bool web(GpMachine m, PcImportKind kind) =>
          PcImportItem(machine: m, kind: kind).needsWeb;
      final pc = _pc('m1', 'One', '192.0.2.5');
      expect(web(pc, PcImportKind.opencode), isTrue);
      expect(web(pc, PcImportKind.terminal), isFalse);
      expect(web(_dshPc('a', 'A', '192.0.2.5'), PcImportKind.dsh), isFalse);
      expect(
        web(_dshPc('a', 'A', '192.0.2.5', localOnly: true), PcImportKind.dsh),
        isTrue,
      );
    });
  });

  group('two PCs swapped their addresses', () {
    // PC a has now the address codeview knows as b's.
    final a = _pc(
      'a',
      'A',
      '192.0.2.5',
      dsh: '0.3',
      dshListen: '192.0.2.5:3080',
      dshWebOn: true,
    );
    const servers = [
      Server(
        id: 'goproxy-b',
        name: 'B',
        url: 'http://192.0.2.5:49374/',
        password: 'of b',
      ),
      Server(
        id: 'goproxy-dsh-b',
        name: 'B · DSH',
        url: 'http://192.0.2.5:3080/',
        type: ServerType.dsh,
      ),
    ];

    test('what is there of the other PC is not taken for it', () {
      expect(pcImportItems([a], servers).map((i) => i.present), [
        false,
        false,
        false,
      ]);
    });

    test('and is not changed', () {
      final plan = planPcImport(
        existing: servers,
        chosen: _webUis([a]),
        adminUrl: 'http://gp:4881',
        passwords: const {'a': 'of a'},
      );
      expect(plan.servers.take(2), servers);
      expect(plan.added, ['A', 'A · DSH']);
    });
  });

  group('terminals', () {
    List<PcImportItem> terminals(List<String> ids) => [
      for (final id in ids)
        PcImportItem(
          machine: _pc(id, 'PC $id', '192.0.2.5'),
          kind: PcImportKind.terminal,
        ),
    ];

    test('one per PC, although all have the address of GoProxy', () {
      final plan = planPcImport(
        existing: const [],
        chosen: terminals(['a', 'b']),
        adminUrl: 'http://gp:4881',
      );
      expect(plan.added, ['PC a · Terminal', 'PC b · Terminal']);
      expect(plan.servers.map((s) => (s.id, s.url, s.type, s.password)), [
        ('goproxy-terminal-a', 'http://gp:4881', ServerType.terminal, null),
        ('goproxy-terminal-b', 'http://gp:4881', ServerType.terminal, null),
      ]);
      final again = planPcImport(
        existing: [plan.servers.first.copyWith(name: 'Mine')],
        chosen: terminals(['a', 'b']),
        adminUrl: 'http://gp:4881',
      );
      expect(again.servers.map((s) => s.name), ['Mine', 'PC b · Terminal']);
      expect(again.unchanged, ['Mine']);
    });

    test('they need no password and no web login', () async {
      final gp = _DshGoProxy(const [])
        ..error = const GoProxyException(403, 'web login needed');
      final plan = await importFromGoProxy(
        session: gp,
        chosen: terminals(['a']),
        existing: () => const [],
        adminUrl: 'http://gp:4881',
      );
      expect(plan.added, ['PC a · Terminal']);
      expect(gp.opened, isEmpty);
    });
  });

  group('DSH', () {
    test('adds a DSH server per openable DSH', () {
      final plan = planPcImport(
        existing: const [],
        chosen: _webUis([_dshPc('pc1', 'PC1', '192.0.2.5')]),
        adminUrl: 'http://gp:4881',
        passwords: const {},
      );
      final server = plan.servers.single;
      expect(server.id, 'goproxy-dsh-pc1');
      expect(server.name, 'PC1 · DSH');
      expect(server.url, 'http://192.0.2.5:3080/');
      expect(server.type, ServerType.dsh);
      expect(server.password, isNull);
      expect(plan.added, ['PC1 · DSH']);
      // A PC with DSH but no opencode is not reported as skipped.
      expect(plan.skipped, isEmpty);
    });

    test('a PC with both gets an OpenCode and a DSH server', () {
      final pc = GpMachine(
        id: 'pc1',
        name: 'PC1',
        host: '192.0.2.5',
        confirmed: true,
        hostKeyChanged: false,
        online: true,
        connected: true,
        webUiHost: '0.0.0.0',
        webUiPort: 49374,
        webUiOn: true,
        checked: DateTime.utc(2026, 12, 18),
        opencodeVersion: '2.5.3',
        dshVersion: '0.3.0-rc.4',
        dshListen: '192.0.2.5:3080',
        dshWebOn: true,
      );
      final plan = planPcImport(
        existing: const [],
        chosen: _webUis([pc]),
        adminUrl: 'http://gp:4881',
        passwords: {'pc1': 'Abc123'},
      );
      expect(plan.servers.map((s) => s.id), ['goproxy-pc1', 'goproxy-dsh-pc1']);
      expect(plan.added, ['PC1', 'PC1 · DSH']);
    });

    test('matches an existing DSH server by address and keeps its name and '
        'zoom', () {
      const mine = Server(
        id: 'manual-dsh',
        name: 'My DSH',
        url: 'http://192.0.2.5:3080',
        type: ServerType.dsh,
        zoomPortrait: 120,
      );
      final plan = planPcImport(
        existing: const [mine],
        chosen: _webUis([_dshPc('pc1', 'PC1', '192.0.2.5')]),
        adminUrl: 'http://gp:4881',
        passwords: const {},
      );
      expect(plan.servers, hasLength(1));
      // It takes the import id, so it signs in through GoProxy by itself.
      expect(plan.servers.single.id, 'goproxy-dsh-pc1');
      expect(plan.servers.single.type, ServerType.dsh);
      expect(plan.servers.single.name, 'My DSH');
      expect(plan.servers.single.zoomPortrait, 120);
      expect(plan.updated, ['My DSH']);
      expect(plan.added, isEmpty);
    });

    test('an OpenCode server at the same address is not taken as DSH', () {
      const opencode = Server(
        id: 'oc',
        name: 'Odd port',
        url: 'http://192.0.2.5:3080/',
      );
      final plan = planPcImport(
        existing: const [opencode],
        chosen: _webUis([_dshPc('pc1', 'PC1', '192.0.2.5')]),
        adminUrl: 'http://gp:4881',
        passwords: const {},
      );
      expect(plan.servers, hasLength(2));
      expect(plan.servers.first, opencode);
    });

    test('updates the address when dshListen changes', () {
      const old = Server(
        id: 'goproxy-dsh-pc1',
        name: 'Mine',
        url: 'http://192.0.2.5:3080/',
        type: ServerType.dsh,
      );
      final plan = planPcImport(
        existing: const [old],
        chosen: _webUis([
          _dshPc('pc1', 'PC1', '192.0.2.9', listen: '192.0.2.9:3090'),
        ]),
        adminUrl: 'http://gp:4881',
        passwords: const {},
      );
      expect(plan.servers.single.url, 'http://192.0.2.9:3090/');
      expect(plan.servers.single.name, 'Mine');
      expect(plan.updated, ['Mine']);
    });

    test('a DSH only on the PC itself is opened through GoProxy', () async {
      final gp = _DshGoProxy([
        _dshPc('lan', 'Lan', '192.0.2.4'),
        _dshPc('a', 'Local', '192.0.2.5', localOnly: true),
        _dshPc('b', 'Loop', '192.0.2.6', listen: '127.0.0.1:3080'),
        _dshPc('c', 'Firewall', '192.0.2.7', webOn: false),
      ]);
      final plan = await importFromGoProxy(
        session: gp,
        chosen: _webUis(gp.pcs),
        adminUrl: 'http://gp:4881',
        existing: () => const [
          Server(
            id: 'goproxy-dsh-a',
            name: 'Mine',
            url: 'http://192.0.2.5:3080/',
            type: ServerType.dsh,
          ),
        ],
        adminPassword: 'pw',
      );
      expect(gp.opened, ['a pw', 'b pw', 'c pw']);
      expect(
        {for (final s in plan.servers) s.name: s.url},
        {
          'Mine': 'http://gp:4883/pc/a/dsh/',
          'Lan · DSH': 'http://192.0.2.4:3080/',
          'Loop · DSH': 'http://gp:4883/pc/b/dsh/',
          'Firewall · DSH': 'http://gp:4883/pc/c/dsh/',
        },
      );
      expect(plan.updated, ['Mine']);
      expect(plan.skipped, isEmpty);
    });

    test('what the user changed while GoProxy was asked stays', () async {
      const mine = Server(id: 'mine', name: 'Mine', url: 'http://192.0.2.1:1');
      var servers = const [mine];
      final gp = _DshGoProxy([_dshPc('b', 'Loop', '192.0.2.6', webOn: false)])
        // Asking the PCs takes seconds; meanwhile a server is renamed.
        ..onOpen = () => servers = [mine.copyWith(name: 'Renamed')];
      final plan = await importFromGoProxy(
        session: gp,
        chosen: _webUis(gp.pcs),
        adminUrl: 'http://gp:4881',
        existing: () => servers,
      );
      expect(plan.servers.map((s) => s.name), ['Renamed', 'Loop · DSH']);
    });

    test('a DSH that cannot be opened is skipped with a reason', () async {
      final gp = _DshGoProxy([
        _dshPc('a', 'Local', '192.0.2.5', listen: '127.0.0.1:3080'),
        _dshPc('b', 'Stopped', '192.0.2.6', listen: ':'),
      ]);
      Future<Map<String, String>> skipped(GoProxyException e) async {
        gp.error = e;
        return (await importFromGoProxy(
          session: gp,
          chosen: _webUis(gp.pcs),
          adminUrl: 'http://gp:4881',
          existing: () => const [],
        )).skipped;
      }

      expect(await skipped(const GoProxyException(404, 'not found')), {
        'Local DSH':
            'DSH only on the PC itself; update GoProxy to open it here',
        'Stopped DSH': 'DSH web UI not running',
      });
      expect(
        (await skipped(const GoProxyException(503, 'no gateway')))['Local DSH'],
        'no gateway',
      );
      // The password question belongs to the caller, not to one PC.
      expect(
        () => skipped(const GoProxyException(401, 'password required')),
        throwsA(isA<GoProxyException>()),
      );
    });

    test('PC without DSH adds nothing for DSH', () {
      final plan = planPcImport(
        existing: const [],
        chosen: _webUis([_pc('m1', 'Office PC', '192.168.1.30')]),
        adminUrl: 'http://gp:4881',
        passwords: {'m1': 'Abc123'},
      );
      expect(plan.servers.map((s) => s.type), [ServerType.opencode]);
      expect(plan.skipped, isEmpty);
    });
  });
}
