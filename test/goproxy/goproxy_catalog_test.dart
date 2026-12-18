import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_catalog.dart';

void main() {
  final raw = {
    'models': ['kimi-k3', 'deepseek-v4.1-flash', 'text-embedding-3'],
    'modelCatalog': {
      'kimi-k3': {
        'displayName': 'Kimi K3',
        'protocol': 'chat',
        'contextWindow': 262144,
        'vision': true,
        'tiers': [
          {
            'label': 'standard',
            'in': 0.6,
            'out': 2.5,
            'cacheRead': 0.15,
            'u': 1.0,
          },
        ],
      },
      'deepseek-v4.1-flash': {
        'displayName': 'DeepSeek V4.1 Flash',
        'tiers': [
          {'label': 'standard', 'in': 0.1, 'out': 0.4, 'u': 1.0},
        ],
      },
    },
    'commandCatalog': [
      {
        'slug': 'kimi-k3',
        'name': 'Kimi K3',
        'input': 0.5,
        'output': 2.0,
        'cacheRead': 0.1,
        'monthly': 3.0,
      },
      {'slug': 'glm-5', 'name': 'GLM 5', 'input': 0.3, 'output': 1.2},
    ],
    'openDesignModels': [
      {
        'id': 'kimi-k3-0905',
        'name': 'Kimi K3',
        'inGoPlan': true,
        'multiplier': 2.0,
        'priceIn': 0.7,
        'priceOut': 2.8,
      },
    ],
  };

  test('rows join the providers by normalized id; shared rows first', () {
    final rows = buildCatalogRows(raw);
    final kimi = rows.first;
    expect(kimi.key, 'kimik3');
    expect(kimi.name, 'Kimi K3');
    expect(kimi.oc?.id, 'kimi-k3');
    expect(kimi.cc?.id, 'commandcode/kimi-k3');
    expect(kimi.od?.id, 'open-design/kimi-k3-0905'); // -0905 joined
    expect(kimi.providers, 3);
    expect(kimi.contextWindow, 262144);
    expect(kimi.vision, isTrue);
    expect(rows.map((r) => r.key), containsAll(['glm5', 'deepseekv41flash']));
  });

  test('the winner is the lowest input + output', () {
    final kimi = buildCatalogRows(raw).first;
    expect(kimi.winner, 'commandcode'); // 0.5 + 2.0 < 0.6 + 2.5 < 0.7 + 2.8
  });

  test('ids shown in opencode; all of them while the list was never set', () {
    final rows = buildCatalogRows(raw);
    final kimi = rows.first;
    expect(kimi.ids, [
      'kimi-k3',
      'commandcode/kimi-k3',
      'open-design/kimi-k3-0905',
    ]);
    expect(isShownInOpencode(kimi, const [], modelsSet: false), isTrue);
    expect(
      isShownInOpencode(kimi, const ['kimi-k3'], modelsSet: true),
      isFalse,
    );
    final all = allOpencodeIds(rows);
    expect(all, isNot(contains('text-embedding-3'))); // embeddings left out
    final next = toggleOpencodeModels(
      rows,
      current: const [],
      modelsSet: false,
      row: kimi,
      show: false,
    );
    expect(next, isNot(contains('kimi-k3')));
    expect(next, contains('commandcode/glm-5'));
    expect(
      toggleOpencodeModels(
        rows,
        current: const ['deepseek-v4.1-flash'],
        modelsSet: true,
        row: kimi,
        show: true,
      ),
      [
        'deepseek-v4.1-flash',
        'kimi-k3',
        'commandcode/kimi-k3',
        'open-design/kimi-k3-0905',
      ],
    );
  });
}
