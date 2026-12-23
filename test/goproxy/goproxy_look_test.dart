import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/accounts_page.dart';
import 'package:codeview/goproxy/ui/admin_pages.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/goproxy_settings_tab.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';
import 'package:codeview/goproxy/ui/sessions_tab.dart';
import 'package:codeview/goproxy/ui/stats_chart.dart';
import 'package:codeview/goproxy/ui/stats_tab.dart';

import 'fake_goproxy.dart';

ThemeData _theme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: Colors.indigo,
    brightness: brightness,
  ),
);

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

/// The contrast of the text [label] to its tinted box on [ground].
double _textContrast(WidgetTester tester, String label, Color ground) {
  final text = find.text(label);
  final box = tester.widget<Container>(
    find.ancestor(of: text, matching: find.byType(Container)).first,
  );
  final tint = (box.decoration! as BoxDecoration).color!;
  return _contrast(
    tester.widget<Text>(text).style!.color!,
    Color.alphaBlend(tint, ground),
  );
}

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;

  setUp(() async {
    fake = FakeGoProxy();
    gp = await fakeController(fake);
  });

  group('small coloured texts can be read', () {
    for (final brightness in Brightness.values) {
      testWidgets('labels, ${brightness.name}', (tester) async {
        final theme = _theme(brightness);
        final scheme = theme.colorScheme;
        final colors = [
          Colors.amber,
          Colors.amber.shade700,
          Colors.green,
          Colors.green.shade600,
          Colors.grey,
          Colors.red,
          scheme.outline,
          scheme.error,
          scheme.primary,
        ];
        await pumpOnPhone(
          tester,
          Scaffold(
            body: Column(
              children: [
                for (final (i, c) in colors.indexed) gpChip('c$i', c),
                machineStatusBadge(
                  GpMachine.fromJson(const {'id': 'm1'}),
                  scheme,
                ),
              ],
            ),
          ),
          theme: theme,
        );
        for (final label in [
          for (var i = 0; i < colors.length; i++) 'c$i',
          'Not confirmed',
        ]) {
          for (final ground in [scheme.surface, scheme.surfaceContainerHigh]) {
            expect(
              _textContrast(tester, label, ground),
              greaterThanOrEqualTo(4.5),
              reason: label,
            );
          }
        }
      });

      testWidgets('warnings in the log, ${brightness.name}', (tester) async {
        final theme = _theme(brightness);
        fake.answers['GET /api/logs'] = (_) => {
          'lines': ['WARN quota is low', 'ERROR no answer'],
        };
        await pumpOnPhone(
          tester,
          LogsPage(controller: gp),
          theme: theme,
          wait: false,
        );
        await pumpFrames(tester);
        await typeAdminPassword(tester);
        await settle(tester);
        for (final line in ['WARN quota is low', 'ERROR no answer']) {
          expect(
            _contrast(
              tester
                  .widget<SelectableText>(
                    find.widgetWithText(SelectableText, line),
                  )
                  .style!
                  .color!,
              theme.colorScheme.surface,
            ),
            greaterThanOrEqualTo(4.5),
            reason: line,
          );
        }
      });
    }
  });

  group('the title bar', () {
    testWidgets(
      'says to connect again when GoProxy refuses the token, with large '
      'letters too',
      (tester) async {
        fake.answers['GET /api/state'] = (_) =>
            throw const GoProxyException(401, 'invalid token');
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpOnPhone(
          tester,
          GoProxyScreen(
            controller: gp,
            onOpenPc: (_) async {},
            onOpenWebUi: () {},
          ),
        );
        final status = tester.widget<Text>(
          find.byKey(const Key('goproxy-core-status')),
        );
        expect(status.data, 'Connect again in Settings');
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets('sessions: when the peak hours end, in words', (tester) async {
    fake.answers['GET /api/sessions'] = (_) => {
      'peak': {
        'active': true,
        'windowEnd': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 2, minutes: 5))
            .toIso8601String(),
      },
      'sessions': <Object?>[],
    };
    await pumpOnPhone(tester, Scaffold(body: SessionsTab(controller: gp)));
    expect(find.textContaining('until in'), findsNothing);
    expect(
      find.textContaining('Peak hours now, they end in 2h'),
      findsOneWidget,
    );
  });

  testWidgets('buttons with only a picture have a name', (tester) async {
    final semantics = tester.ensureSemantics();
    fake.answers['GET /api/state'] = (_) => {
      'version': '1.1.0',
      'accounts': [
        {'id': 'a1', 'name': 'Alpha', 'enabled': true, 'state': 'ok'},
        {'id': 'a2', 'name': 'Beta', 'enabled': true, 'state': 'ok'},
      ],
      'groups': [
        {
          'id': 'g1',
          'name': 'Pool',
          'enabled': true,
          'accounts': ['a1', 'a2'],
        },
      ],
    };
    await pumpOnPhone(tester, ProvidersPane(controller: gp));
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await settle(tester);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    for (final name in ['Move up', 'Move down', 'Remove from the group']) {
      expect(find.byTooltip(name), findsWidgets, reason: name);
    }
    semantics.dispose();
  });

  testWidgets('the MCP address and hidden passwords: their buttons too', (
    tester,
  ) async {
    fake.answers['GET /api/mcp'] = (_) => {
      'enabled': true,
      'url': 'http://192.0.2.10:4880/mcp',
      'keys': <Object?>[],
    };
    await pumpOnPhone(tester, McpPage(controller: gp), wait: false);
    await pumpFrames(tester);
    await typeAdminPassword(tester);
    expect(find.byTooltip('Copy the address'), findsOneWidget);

    final other = GoProxyController(store: gp.store);
    addTearDown(other.dispose);
    await pumpOnPhone(
      tester,
      Scaffold(body: GoProxySettingsTab(controller: other)),
    );
    await tapInList(tester, find.byTooltip('Show the password'));
    expect(find.byTooltip('Hide the password'), findsOneWidget);
  });

  group('statistics', () {
    late Completer<void>? gate;

    Map<String, Object?> bucket(int minute, int requests) => {
      'time': DateTime.utc(2026, 12, 18, 10, minute).toIso8601String(),
      'freshInput': requests * 10,
      'cached': 0,
      'output': 0,
      'requests': requests,
      'errors': 0,
      'tps': 10,
    };

    setUp(() {
      gate = null;
      var total = 100;
      fake.answers.addAll({
        'GET /api/stats': (_) async {
          final n = total++;
          await gate?.future;
          return {
            'stats': {
              'totalRequests': n,
              'errorRequests': 1,
              'perModel': {
                'kimi-k3': {
                  'model': 'kimi-k3',
                  'requests': 70,
                  'errorRequests': 3,
                },
              },
              'perUser': <String, Object?>{},
            },
          };
        },
        'GET /api/stats/series': (_) async {
          await gate?.future;
          return {
            'series': {
              'bucketSeconds': 1800,
              'buckets': [bucket(0, 3), bucket(30, 5)],
            },
          };
        },
        'GET /api/stats/providers': (_) => <String, Object?>{},
        'GET /api/stats/failed': (_) => <String, Object?>{},
      });
    });

    testWidgets('another period: the old figures stay, faded, until the new '
        'ones are there', (tester) async {
      await pumpOnPhone(tester, Scaffold(body: StatsTab(controller: gp)));
      expect(find.byType(ActivityChart), findsOneWidget);
      final wait = gate = Completer<void>();
      await tester.tap(find.text('7 d'));
      await pumpFrames(tester);
      expect(find.byType(ActivityChart), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      double opacity() => tester
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.byType(ActivityChart),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      expect(opacity(), lessThan(0.6));
      wait.complete();
      await settle(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(opacity(), 1);
    });

    testWidgets('a long line in a closed section is cut, not the title', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpOnPhone(tester, Scaffold(body: StatsTab(controller: gp)));
      await bringUp(tester, find.text('Totals'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('failed requests of a model: its whole row opens them', (
      tester,
    ) async {
      await pumpOnPhone(tester, Scaffold(body: StatsTab(controller: gp)));
      await tapInList(tester, find.byKey(const Key('goproxy-fold-models')));
      final row = find.byKey(const Key('goproxy-model-failed-kimi-k3'));
      await bringUp(tester, row);
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      await tester.tap(row);
      await settle(tester);
      expect(find.text('Failed · kimi-k3'), findsOneWidget);
    });

    testWidgets('the picked bar is the same time after new figures', (
      tester,
    ) async {
      GpSeries series(List<Map<String, Object?>> buckets) => GpSeries.fromJson({
        'series': {'bucketSeconds': 1800, 'buckets': buckets},
      });
      final shown = ValueNotifier(series([bucket(0, 3), bucket(30, 5)]));
      addTearDown(shown.dispose);
      await pumpOnPhone(
        tester,
        Scaffold(
          body: ValueListenableBuilder(
            valueListenable: shown,
            builder: (_, s, _) => ActivityChart(series: s),
          ),
        ),
      );
      final bars = find.byKey(const Key('goproxy-chart-bars'));
      await tester.tapAt(tester.getTopRight(bars) + const Offset(-20, 60));
      await settle(tester);
      String tip() => tester
          .widget<Text>(find.byKey(const Key('goproxy-chart-tooltip')))
          .data!;
      expect(tip(), contains('New 50'));
      // Half an hour later: the first bar is gone, a new one came.
      shown.value = series([bucket(30, 5), bucket(45, 9)]);
      await settle(tester);
      expect(tip(), contains('New 50'));
      shown.value = series([bucket(45, 9)]);
      await settle(tester);
      expect(find.byKey(const Key('goproxy-chart-tooltip')), findsNothing);
    });

    testWidgets('the chart has words for a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpOnPhone(tester, Scaffold(body: StatsTab(controller: gp)));
      expect(find.bySemanticsLabel(RegExp('Tokens over time')), findsOneWidget);
      semantics.dispose();
    });
  });
}
