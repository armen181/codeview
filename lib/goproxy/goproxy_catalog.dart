/// The Models page's catalog (go-proxy web UI `providerGroups`): OpenCode
/// Go, Command Code and Open-Design models joined by a normalized id.
library;

/// One provider's offer of a model. Prices are USD per 1M tokens.
class CatalogOffer {
  const CatalogOffer({
    required this.provider,
    required this.id,
    this.input,
    this.output,
    this.cacheRead,
    this.monthly,
    this.multiplier,
    this.inGoPlan,
    this.protocol = '',
    this.tiers = const [],
  });

  /// opencode | commandcode | open-design.
  final String provider;

  /// The id opencode uses (`kimi-k3`, `commandcode/kimi-k3`, …).
  final String id;
  final double? input;
  final double? output;
  final double? cacheRead;

  /// Monthly allowance factor (`u`) or monthly credits.
  final double? monthly;

  /// Open-Design credit multiplier.
  final double? multiplier;
  final bool? inGoPlan;
  final String protocol;

  /// OpenCode pricing tiers (label, in, out, cacheRead).
  final List<Map<String, Object?>> tiers;

  bool get priced => input != null && output != null;
  double get total => (input ?? 0) + (output ?? 0);
}

class CatalogRow {
  CatalogRow({required this.key, required this.name});

  final String key;
  String name;
  CatalogOffer? oc;
  CatalogOffer? cc;
  CatalogOffer? od;
  int contextWindow = 0;
  bool vision = false;

  List<CatalogOffer> get offers => [?oc, ?cc, ?od];
  int get providers => offers.length;

  /// The ids opencode lists for this row.
  List<String> get ids => [for (final o in offers) o.id];

  /// The cheapest provider (lowest input + output; a tie within 0.001 goes
  /// to the higher monthly allowance). Null without two priced offers.
  String? get winner {
    final priced = offers.where((o) => o.priced).toList();
    if (priced.length < 2) return null;
    priced.sort((a, b) {
      final d = a.total - b.total;
      if (d.abs() > 0.001) return d < 0 ? -1 : 1;
      return (b.monthly ?? 0).compareTo(a.monthly ?? 0);
    });
    return priced.first.provider;
  }
}

double? _d(Object? v) => v is num ? v.toDouble() : null;

String normalizeModel(String id) =>
    id.split('/').last.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Builds the rows from `/api/state` ([raw]); shared rows first.
List<CatalogRow> buildCatalogRows(Map<String, Object?> raw) {
  final rows = <String, CatalogRow>{};
  CatalogRow row(String key, String name) =>
      rows.putIfAbsent(key, () => CatalogRow(key: key, name: name));

  final catalog = raw['modelCatalog'] is Map
      ? (raw['modelCatalog'] as Map).cast<String, Object?>()
      : const <String, Object?>{};
  final prices = raw['prices'] is Map
      ? (raw['prices'] as Map).cast<String, Object?>()
      : const <String, Object?>{};
  for (final id in (raw['models'] is List ? raw['models'] as List : const [])) {
    if (id is! String || id.toLowerCase().contains('embed')) continue;
    final c = catalog[id] is Map
        ? (catalog[id] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final tiers = [
      for (final t in (c['tiers'] is List ? c['tiers'] as List : const []))
        if (t is Map) t.cast<String, Object?>(),
    ];
    final p = prices[id] is Map
        ? (prices[id] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final first = tiers.isNotEmpty ? tiers.first : p;
    final r = row(
      normalizeModel(id),
      c['displayName'] is String ? c['displayName'] as String : id,
    );
    r.oc = CatalogOffer(
      provider: 'opencode',
      id: id,
      input: _d(first['in']),
      output: _d(first['out']),
      cacheRead: _d(first['cacheRead']),
      monthly: _d(first['u']),
      protocol: c['protocol'] is String ? c['protocol'] as String : '',
      tiers: tiers,
    );
    if (c['contextWindow'] is num) {
      r.contextWindow = (c['contextWindow'] as num).toInt();
    }
    if (c['vision'] == true) r.vision = true;
  }
  for (final m
      in (raw['commandCatalog'] is List
          ? raw['commandCatalog'] as List
          : const [])) {
    if (m is! Map || m['slug'] is! String) continue;
    final slug = m['slug'] as String;
    final r = row(
      normalizeModel(slug),
      m['name'] is String ? m['name'] as String : slug,
    );
    r.cc = CatalogOffer(
      provider: 'commandcode',
      id: 'commandcode/$slug',
      input: _d(m['input']),
      output: _d(m['output']),
      cacheRead: _d(m['cacheRead']),
      monthly: _d(m['monthly']),
    );
    if (r.contextWindow == 0 && m['contextWindow'] is num) {
      r.contextWindow = (m['contextWindow'] as num).toInt();
    }
    if (m['vision'] == true) r.vision = true;
  }
  for (final m
      in (raw['openDesignModels'] is List
          ? raw['openDesignModels'] as List
          : const [])) {
    if (m is! Map || m['id'] is! String) continue;
    final id = m['id'] as String;
    final r = row(
      normalizeModel(id.replaceFirst(RegExp(r'-\d{4}$'), '')),
      m['name'] is String ? m['name'] as String : id,
    );
    r.od = CatalogOffer(
      provider: 'open-design',
      id: 'open-design/$id',
      input: _d(m['priceIn']),
      output: _d(m['priceOut']),
      cacheRead: _d(m['priceCacheRead']),
      multiplier: _d(m['multiplier']),
      inGoPlan: m['inGoPlan'] is bool ? m['inGoPlan'] as bool : null,
    );
    if (r.contextWindow == 0 && m['contextWindow'] is num) {
      r.contextWindow = (m['contextWindow'] as num).toInt();
    }
  }
  final list = rows.values.toList()
    ..sort((a, b) {
      final shared = (b.providers >= 2 ? 1 : 0) - (a.providers >= 2 ? 1 : 0);
      if (shared != 0) return shared;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return list;
}

/// Every id opencode could show (embeddings left out).
List<String> allOpencodeIds(List<CatalogRow> rows) => [
  for (final r in rows) ...r.ids,
];

/// Checked when all of the row's ids are shown; while the list was never
/// set ([modelsSet] false) every model counts as shown.
bool isShownInOpencode(
  CatalogRow row,
  List<String> shown, {
  required bool modelsSet,
}) => !modelsSet || row.ids.every(shown.contains);

/// The full new "Show in opencode" list after turning [row] on or off.
List<String> toggleOpencodeModels(
  List<CatalogRow> rows, {
  required List<String> current,
  required bool modelsSet,
  required CatalogRow row,
  required bool show,
}) {
  final base = modelsSet ? List.of(current) : allOpencodeIds(rows);
  if (show) {
    for (final id in row.ids) {
      if (!base.contains(id)) base.add(id);
    }
    return base;
  }
  return [
    for (final id in base)
      if (!row.ids.contains(id)) id,
  ];
}
