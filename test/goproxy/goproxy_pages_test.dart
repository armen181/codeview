import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';

Map<String, Object?> _stateJson() => {
  'version': '1.0.0',
  'settings': {
    'proxyPort': 4890,
    'switchThreshold': 0.9,
    'exactAccountOrder': false,
    'crossProviderFailover': false,
    'quotaWaitHours': 12,
  },
  'routing': {
    'rules': [
      {
        'model': '*',
        'chain': ['a1'],
        'useOthers': true,
      },
    ],
    'order': ['a1', 'a2'],
    'preferred': '',
    'paused': false,
  },
  'health5m': {'level': 'green', 'requests': 2},
  'accounts': [
    {'id': 'a1', 'name': 'Alpha', 'enabled': true, 'state': 'ok'},
    {'id': 'a2', 'name': 'Beta', 'enabled': true, 'state': 'ok'},
  ],
  'requests': [
    {
      'id': 'r1',
      'model': 'kimi-k3',
      'accountId': 'a1',
      'status': 200,
      'latencyMs': 800,
      'captured': true,
      'tokens': {'input': 10, 'output': 4},
    },
  ],
};

Map<String, Object?> _model(
  String id,
  String name, {
  bool popular = true,
  bool pinned = false,
}) => {
  'key': id,
  'id': id,
  'name': name,
  'popular': popular,
  'pinned': pinned,
  'requests': popular ? 12 : 0,
  'context': 262144,
  'maxOutput': 32768,
  'vision': true,
  'next': {'accountId': 'a1', 'accountName': 'Alpha', 'provider': 'opencode'},
  'because': 'its quota resets first, in 2 h',
  'opencodeIds': [id],
  'inOpencode': true,
  'offers': [
    {
      'provider': 'opencode',
      'id': 'opencode-go/$id',
      'usable': true,
      'cheapest': true,
      'price': {
        'input': 0.6,
        'output': 2.5,
        'cacheRead': 0.15,
        'peakInput': 1.2,
        'peakOutput': 5,
      },
    },
    {
      'provider': 'commandcode',
      'id': 'commandcode/$id',
      'usable': false,
      'why': 'no Command Code account',
    },
  ],
};

class _Fake extends GoProxyClient {
  _Fake() : super(adminUrl: 'http://gp');

  final calls = <String>[];

  /// An older GoProxy: it answers 404 to what it does not know.
  bool old = false;
  String preview = 'next';

  T _known<T>(T value) =>
      old ? throw const GoProxyException(404, '404 page not found') : value;

  @override
  Future<GpCatalog> models() async => _known(
    GpCatalog.fromJson({
      'days': 30,
      'families': [
        {
          'name': 'Kimi',
          'requests': 12,
          'models': [
            _model('kimi-k3', 'Kimi K3'),
            _model('kimi-old', 'Kimi Old', popular: false),
          ],
        },
        {
          'name': 'GLM',
          'models': [_model('glm-5.2', 'GLM 5.2', popular: false)],
        },
      ],
    }),
  );

  @override
  Future<void> pinModel(String model, {required bool pinned}) async =>
      calls.add('pin $model $pinned');

  @override
  Future<GpPreview> routingPreview(String model) async {
    calls.add('preview $model');
    return _known(
      GpPreview.fromJson({
        if (preview == 'next') ...{
          'next': {'accountName': 'Alpha', 'provider': 'opencode'},
          'because': 'its quota resets first, in 2 h',
        } else
          'error': {'message': 'All accounts are turned off.'},
        'accounts': [
          {
            'id': 'a1',
            'name': 'Alpha',
            'provider': 'opencode',
            'place': 1,
            'state': 'next',
            'because': 'its quota resets first, in 2 h',
          },
          {
            'id': 'a2',
            'name': 'Beta',
            'provider': 'commandcode',
            'place': 0,
            'state': 'waiting',
            'because': 'out of quota for another 3 h',
          },
        ],
      }),
    );
  }

  Map<String, Object?> settingsJson = {
    'proxyPort': 4880,
    'pollIntervalSec': 60,
    'opencode': {'publicURL': '', 'models': <String>[], 'modelsSet': false},
  };

  @override
  Future<GpState> state() async => GpState.fromJson(_stateJson());

  @override
  Future<GpStats> stats({int? minutes, int hours = 24, String? userId}) async =>
      GpStats.fromJson({
        'stats': {'totalRequests': 2},
      });

  @override
  Future<GpSeries> statsSeries({
    int hours = 24,
    String? userId,
    String? sessionId,
    DateTime? from,
    DateTime? to,
  }) async => GpSeries.fromJson({'series': <String, Object?>{}});

  @override
  Future<GpProviderLimits> providerLimits({String? userId}) async =>
      GpProviderLimits.fromJson(const <String, Object?>{});

  @override
  Future<GpSessions> sessions() async =>
      GpSessions.fromJson(const <String, Object?>{});

  @override
  Future<List<GpMachine>> machines() async => const [];

  @override
  Future<Map<String, Object?>> addAccount({
    required String name,
    required String key,
    required String provider,
    String? controlKey,
  }) async {
    calls.add('add $provider $name $key');
    return {};
  }

  @override
  Future<void> updateAccount(
    String id, {
    String? name,
    String? key,
    String? provider,
    bool? enabled,
    String? controlKey,
    bool? clearControlKey,
    Map<String, Object?>? vpn,
  }) async => calls.add('update $id enabled=$enabled');

  @override
  Future<void> setAccountOrder(List<String> order) async =>
      calls.add('order ${order.join(',')}');

  @override
  Future<List<GpUser>> users() async => [
    const GpUser(id: 'u1', name: 'codeview', enabled: true),
  ];

  @override
  Future<String> createUser({
    required String name,
    double monthlyBudget = 0,
  }) async {
    calls.add('user $name $monthlyBudget');
    return 'tok_new_user';
  }

  @override
  Future<void> setRouting({
    required List<Map<String, Object?>> rules,
    required String preferred,
  }) async => calls.add(
    'routing ${rules.map((r) => '${r['model']}:${(r['chain'] as List).join('>')}${r['useOthers'] == true ? '+' : ''}').join(' ')} first=$preferred',
  );

  @override
  Future<Map<String, Object?>> settings() async => settingsJson;

  @override
  Future<Map<String, Object?>> saveSettings(Map<String, Object?> patch) async {
    calls.add('settings ${patch.keys.join(',')}');
    if (patch.values.first is! Map) calls.add('= ${patch.values.join(',')}');
    if (patch['opencode'] is Map) {
      calls.add('opencode models ${(patch['opencode'] as Map)['models']}');
    }
    return {};
  }

  @override
  Future<List<GpDeviceTokenInfo>> deviceTokens() async => const [];

  @override
  Future<GpSignins> signins() async => GpSignins.fromJson({
    'pending': [
      {'userCode': 'AB12-CD34', 'ip': '192.168.1.9', 'userAgent': 'opencode'},
    ],
    'users': <Object>[],
  });

  @override
  Future<void> approveSignin(
    String userCode, {
    String? userId,
    String? newUserName,
  }) async => calls.add('approve $userCode ${userId ?? newUserName}');

  @override
  Future<GpMcp> mcp() async =>
      GpMcp.fromJson({'enabled': false, 'url': 'http://gp:4880/mcp'});

  @override
  Future<GpMcp> setMcp({required bool enabled, String? password}) async {
    calls.add('mcp $enabled ${password ?? '-'}');
    // A session older than 10 minutes: GoProxy wants the password again.
    if (enabled && password == null) {
      throw const GoProxyException(401, 'password required');
    }
    return GpMcp.fromJson({'enabled': enabled});
  }

  @override
  Future<List<GpRequest>> requests({int n = 200}) async => [
    GpRequest.fromJson(
      _stateJson()['requests'] is List
          ? (_stateJson()['requests'] as List).first
          : null,
    ),
  ];

  @override
  Future<String> requestBody(String id) async => '{"model": "kimi-k3"}';

  @override
  Future<GpCapturedResponse> requestResponse(String id) async =>
      const GpCapturedResponse(
        status: 200,
        contentType: 'application/json',
        body: '{"ok":true}',
        truncated: false,
      );
}

void main() {
  late _Fake fake;
  late GoProxyController gp;
  late List<String> logins;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setGoProxy(
      const GoProxyConnection(
        adminUrl: 'http://gp:4881',
        proxyUrl: 'http://gp:4880',
        deviceToken: 'gpx_1',
      ),
    );
    fake = _Fake();
    logins = [];
    gp = GoProxyController(
      store: store,
      clientFor: (_) => fake,
      webClientFor: (_, _) => fake,
      login: (url, user, password) async {
        logins.add(password);
        return const GoProxyLogin(token: 's', mustChangePassword: false);
      },
    );
    await gp.load();
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: GoProxyScreen(
          controller: gp,
          onOpenPc: (_) async {},
          pollEvery: const Duration(hours: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key('goproxy-more-$key')));
    await tester.pumpAndSettle();
  }

  /// Pages that ask for the web login first: a spinner runs behind the
  /// password dialog, so pump frames instead of settling.
  Future<void> openAsking(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key('goproxy-more-$key')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> adminPassword(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('goproxy-admin-password')),
      'adminpw',
    );
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();
  }

  testWidgets('every More page opens', (tester) async {
    await pump(tester);
    for (final key in [
      'accounts',
      'routing',
      'models',
      'settings',
      'requests',
    ]) {
      await open(tester, key);
      expect(tester.takeException(), isNull, reason: key);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('accounts: add, pause, move down', (tester) async {
    await pump(tester);
    await open(tester, 'accounts');
    expect(find.text('Alpha'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goproxy-add-account')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('goproxy-account-name')),
      'New',
    );
    await tester.enterText(
      find.byKey(const Key('goproxy-account-key')),
      'sk-9',
    );
    await tester.tap(find.byKey(const Key('goproxy-account-save')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('add opencode New sk-9'));

    await tester.tap(find.byKey(const Key('goproxy-account-menu-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('update a1 enabled=false'));

    await tester.tap(find.byKey(const Key('goproxy-account-menu-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move down'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('order a2,a1'));
  });

  testWidgets('users: add shows the token once', (tester) async {
    await pump(tester);
    await open(tester, 'accounts');
    await tester.tap(find.text('Users'));
    await tester.pumpAndSettle();
    expect(find.text('codeview'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-add-user')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('gp-prompt-field')), 'bob');
    await tester.tap(find.byKey(const Key('gp-prompt-ok')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('gp-prompt-field')), '25');
    await tester.tap(find.byKey(const Key('gp-prompt-ok')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('user bob 25.0'));
    expect(find.text('tok_new_user'), findsOneWidget);
  });

  testWidgets('routing: who is next and why, for the most used model', (
    tester,
  ) async {
    await pump(tester);
    await open(tester, 'routing');
    expect(fake.calls, contains('preview kimi-k3'));
    expect(
      find.textContaining('because its quota resets first, in 2 h'),
      findsOneWidget,
    );
    expect(find.text('out of quota for another 3 h'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goproxy-routing-model')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goproxy-pick-search')), 'glm');
    await tester.pumpAndSettle();
    expect(find.text('Kimi Old'), findsNothing);
    fake.preview = 'none';
    await tester.tap(find.text('GLM 5.2'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('preview glm-5.2'));
    expect(find.textContaining('All accounts are turned off.'), findsOneWidget);
  });

  testWidgets('routing: a new exception keeps the default rule last and says '
      'whether other accounts help out', (tester) async {
    await pump(tester);
    await open(tester, 'routing');
    final add = find.byKey(const Key('goproxy-add-rule'));
    await tester.scrollUntilVisible(
      add,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-rule-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kimi K3').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-rule-pick-a2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-rule-stop')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Beta. When it is out, requests wait or stop'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('goproxy-rule-save')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('routing kimi-k3:a2 *:a1+ first='));
  });

  testWidgets('routing: order, use first and the limits', (tester) async {
    await pump(tester);
    await open(tester, 'routing');
    final page = find.byType(Scrollable).first;
    Future<void> tap(Key key) async {
      await tester.scrollUntilVisible(find.byKey(key), 150, scrollable: page);
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await tap(const Key('goproxy-order-exact'));
    expect(fake.calls, contains('settings exactAccountOrder'));
    await tap(const Key('goproxy-order-down-a1'));
    expect(fake.calls, contains('order a2,a1'));
    await tap(const Key('goproxy-order-first-a2'));
    expect(fake.calls, contains('routing *:a1+ first=a2'));
    await tap(const Key('goproxy-cross-provider'));
    expect(fake.calls, contains('settings crossProviderFailover'));
    await tap(const Key('goproxy-quota-wait'));
    await tester.tap(find.text('Wait up to 1 hour').last);
    await tester.pumpAndSettle();
    expect(fake.calls, containsAllInOrder(['settings quotaWaitHours', '= 1']));
  });

  testWidgets('models: the most used first, all of them behind one button', (
    tester,
  ) async {
    await pump(tester);
    await open(tester, 'models');
    expect(find.text('Kimi K3'), findsOneWidget);
    expect(find.text('Kimi Old'), findsNothing);
    expect(find.text(r'$0.60 in · $2.50 out'), findsOneWidget);
    expect(find.text('cheapest'), findsOneWidget);
    expect(find.textContaining('no Command Code account'), findsOneWidget);
    expect(find.textContaining('its quota resets first'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goproxy-models-all')));
    await tester.pumpAndSettle();
    expect(find.text('Kimi Old'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-pin-kimi-k3')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('pin kimi-k3 true'));
  });

  testWidgets('models: search finds every model', (tester) async {
    await pump(tester);
    await open(tester, 'models');
    await tester.enterText(
      find.byKey(const Key('goproxy-models-search')),
      'glm',
    );
    await tester.pumpAndSettle();
    expect(find.text('GLM 5.2'), findsOneWidget);
    expect(find.text('Kimi K3'), findsNothing);
  });

  testWidgets('models: the prices of a model stand at the right edge', (
    tester,
  ) async {
    await pump(tester);
    await open(tester, 'models');
    await tester.tap(find.text('Kimi K3'));
    await tester.pumpAndSettle();
    final price = find.textContaining(RegExp(r'^\$[0-9.]+ read$'));
    await tester.scrollUntilVisible(
      price,
      150,
      scrollable: find.byType(Scrollable).last,
    );
    // The page's width without its 16 px margins.
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final box = tester.getRect(price);
    expect(tester.widget<Text>(price).textAlign, TextAlign.end);
    expect(box.right, closeTo(width - 16, 1));
    expect(find.text('This provider first'), findsWidgets);
    // The port is the one GoProxy says, not always 4880.
    expect(find.textContaining(':4890/v1'), findsOneWidget);
  });

  testWidgets('models: hiding one in opencode saves the full list', (
    tester,
  ) async {
    await pump(tester);
    await open(tester, 'models');
    await tester.tap(find.text('Kimi K3'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-show-in-opencode')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('opencode models [kimi-old, glm-5.2]'));
  });

  testWidgets('an older GoProxy: the pages say what to do', (tester) async {
    fake.old = true;
    await pump(tester);
    for (final page in ['models', 'routing']) {
      await open(tester, page);
      expect(
        find.textContaining('Update GoProxy'),
        findsOneWidget,
        reason: page,
      );
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('settings: poll interval and the advanced editor save only '
      'what changed', (tester) async {
    await pump(tester);
    await open(tester, 'settings');
    await tester.tap(find.text('Quota checks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 min'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 min').last);
    await tester.pumpAndSettle();
    expect(fake.calls, contains('settings pollIntervalSec'));

    await tester.scrollUntilVisible(
      find.byKey(const Key('goproxy-advanced-settings')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('goproxy-advanced-settings')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('goproxy-raw-text'));
    final text = tester.widget<TextField>(field).controller!.text;
    await tester.enterText(
      field,
      text.replaceFirst('"proxyPort": 4880', '"proxyPort": 4890'),
    );
    await tester.tap(find.byKey(const Key('goproxy-raw-save')));
    await tester.pumpAndSettle();
    expect(fake.calls, containsAllInOrder(['settings proxyPort', '= 4890']));
  });

  testWidgets('sign-ins: approve for a new user (web login asked)', (
    tester,
  ) async {
    await pump(tester);
    await openAsking(tester, 'signins');
    await adminPassword(tester);
    expect(find.text('AB12-CD34'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-approve-AB12-CD34')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('approve AB12-CD34 opencode on 192.168.1.9'));
    expect(logins, ['adminpw']);
  });

  testWidgets('MCP: turning it on goes through the password re-check', (
    tester,
  ) async {
    await pump(tester);
    await openAsking(tester, 'mcp');
    await adminPassword(tester);
    await tester.tap(find.byKey(const Key('goproxy-mcp-switch')));
    await tester.pumpAndSettle();
    // GoProxy asks for the re-check: prompted once, then sent with it.
    await adminPassword(tester);
    expect(fake.calls, ['mcp true -', 'mcp true adminpw']);
    expect(logins, ['adminpw']); // the session itself was kept
  });

  testWidgets('request log: inspect shows the captured request', (
    tester,
  ) async {
    await pump(tester);
    await open(tester, 'requests');
    await tester.tap(find.byKey(const Key('goproxy-request-menu-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"model": "kimi-k3"'), findsOneWidget);
  });
}
