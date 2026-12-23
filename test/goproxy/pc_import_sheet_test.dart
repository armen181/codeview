import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/pc_import_sheet.dart';
import 'package:codeview/models/server.dart';

import 'fake_goproxy.dart';

GpMachine _pc(String id, {bool online = true, bool lan = true}) =>
    GpMachine.listFromJson({
      'machines': [
        {
          'id': id,
          'name': 'PC $id',
          'host': '192.0.2.5',
          'confirmed': true,
          'status': {
            'online': online,
            'checked': '2026-12-24T11:00:00Z',
            'opencodeVersion': '2.5.3',
            'webUIHost': lan ? '0.0.0.0' : '127.0.0.1',
            'webUIOn': true,
            'dshVersion': '0.3.0',
            'dshListen': '192.0.2.5:3080',
            'dshWebOn': true,
          },
        },
      ],
    }).single;

const _done = PcImportPlan(
  servers: [],
  added: ['x'],
  updated: [],
  unchanged: [],
  skipped: {},
);

void main() {
  late List<GpMachine> pcs;
  late List<Server> have;
  late List<List<String>> imports;

  /// What the import answers.
  late Future<PcImportPlan?> Function() answer;
  Object? result;

  setUp(() {
    pcs = [_pc('a')];
    have = const [];
    imports = [];
    answer = () async => _done;
    result = 'open';
  });

  Future<void> open(
    WidgetTester tester, {
    Future<List<GpMachine>> Function()? machines,
  }) async {
    await pumpOnPhone(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showPcImportSheet(
              context,
              machines: machines ?? () async => pcs,
              existing: () => have,
              import: (_, chosen) {
                imports.add([for (final i in chosen) i.serverId]);
                return answer();
              },
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await pumpFrames(tester);
  }

  CheckboxListTile box(WidgetTester tester, String id) =>
      tester.widget(find.byKey(Key('pc-import-$id')));

  Future<void> tick(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(Key('pc-import-$id')));
    await tester.pump();
  }

  final go = find.byKey(const Key('pc-import-go'));

  testWidgets('web UIs are ticked, a new terminal is not; only what is ticked '
      'is imported', (tester) async {
    await open(tester);
    expect(box(tester, 'goproxy-a').value, isTrue);
    expect(box(tester, 'goproxy-dsh-a').value, isTrue);
    expect(box(tester, 'goproxy-terminal-a').value, isFalse);
    expect(find.text('Import 2'), findsOneWidget);
    await tick(tester, 'goproxy-dsh-a');
    await tick(tester, 'goproxy-terminal-a');
    expect(find.text('Import 2'), findsOneWidget);
    expect(imports, isEmpty);
    await tester.tap(go);
    await pumpFrames(tester);
    expect(imports, [
      ['goproxy-a', 'goproxy-terminal-a'],
    ]);
    expect(result, _done);
    expect(go, findsNothing);
  });

  testWidgets('what codeview has says so, a terminal is ticked then', (
    tester,
  ) async {
    have = const [
      Server(
        id: 'goproxy-terminal-a',
        name: 'T',
        url: 'http://gp:4881',
        type: ServerType.terminal,
      ),
    ];
    await open(tester);
    expect(box(tester, 'goproxy-terminal-a').value, isTrue);
    expect(find.text('already in codeview'), findsOneWidget);
    expect(find.textContaining('stays as it is'), findsOneWidget);
  });

  testWidgets('without a tick there is nothing to import', (tester) async {
    await open(tester);
    expect(find.textContaining('stays as it is'), findsNothing);
    await tick(tester, 'goproxy-a');
    await tick(tester, 'goproxy-dsh-a');
    expect(tester.widget<FilledButton>(go).onPressed, isNull);
    expect(find.text('Import'), findsOneWidget);
  });

  testWidgets('what cannot be opened says why, and cannot be ticked', (
    tester,
  ) async {
    pcs = [_pc('a', lan: false), _pc('b', online: false)];
    await open(tester);
    expect(box(tester, 'goproxy-a').value, isFalse);
    expect(box(tester, 'goproxy-a').onChanged, isNull);
    expect(find.text('web UI not on the local network'), findsOneWidget);
    expect(find.text('PC b'), findsOneWidget);
    expect(find.text('offline'), findsOneWidget);
    expect(find.byKey(const Key('pc-import-goproxy-b')), findsNothing);
  });

  testWidgets('a cancelled password or a "no" keeps the choice', (
    tester,
  ) async {
    answer = () async => null;
    await open(tester);
    await tick(tester, 'goproxy-dsh-a');
    await tester.tap(go);
    await pumpFrames(tester);
    expect(go, findsOneWidget);
    expect(box(tester, 'goproxy-dsh-a').value, isFalse);

    answer = () async => throw const GoProxyException(0, 'no answer');
    await tester.tap(go);
    await pumpFrames(tester);
    expect(find.text('no answer'), findsOneWidget);

    final slow = Completer<PcImportPlan?>();
    answer = () => slow.future;
    await tester.tap(go);
    await tester.pump();
    expect(find.text('no answer'), findsNothing);
    expect(find.text('Importing…'), findsOneWidget);
    expect(tester.widget<FilledButton>(go).onPressed, isNull);
    slow.complete(_done);
    await pumpFrames(tester);
    expect(result, _done);
    expect(imports, hasLength(3));
  });

  testWidgets('Cancel imports nothing', (tester) async {
    await open(tester);
    await tester.tap(find.text('Cancel'));
    await pumpFrames(tester);
    expect(result, isNull);
    expect(imports, isEmpty);
  });

  testWidgets('a list that did not come can be asked for again', (
    tester,
  ) async {
    var tries = 0;
    await open(
      tester,
      machines: () async => ++tries == 1
          ? throw const GoProxyException(0, 'GoProxy does not answer')
          : pcs,
    );
    expect(find.text('GoProxy does not answer'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pc-import-retry')));
    await pumpFrames(tester);
    expect(find.text('GoProxy does not answer'), findsNothing);
    expect(find.text('Import 2'), findsOneWidget);
  });

  testWidgets('no PCs: says where they come from', (tester) async {
    pcs = [];
    await open(tester);
    expect(find.textContaining('no Remote PCs yet'), findsOneWidget);
    expect(tester.widget<FilledButton>(go).onPressed, isNull);
  });

  testWidgets('many PCs scroll, the button stays', (tester) async {
    pcs = [for (var i = 0; i < 12; i++) _pc('$i')];
    await open(tester);
    expect(find.text('Import 24').hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('PC 11'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
  });
}
