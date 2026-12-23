part of 'goproxy_models.dart';

/// `GET /api/models`: every model once, by family, the most used first.
/// GoProxy joins the providers' lists; codeview only shows them.
class GpCatalog {
  const GpCatalog({required this.days, required this.families});

  factory GpCatalog.fromJson(Object? json) {
    final m = _map(json);
    return GpCatalog(
      days: _int(m['days']),
      families: [
        for (final f in _list(m['families']))
          GpFamily(
            name: _str(_map(f)['name']),
            requests: _int(_map(f)['requests']),
            models: [
              for (final x in _list(_map(f)['models'])) GpModel.fromJson(x),
            ],
          ),
      ],
    );
  }

  /// "Most used" counts the last [days] days.
  final int days;
  final List<GpFamily> families;

  List<GpModel> get models => [for (final f in families) ...f.models];

  /// The model a client means by any of its names, else null.
  GpModel? find(String id) {
    final want = _plain(id);
    return models
        .where(
          (m) =>
              m.key == want ||
              _plain(m.id) == want ||
              m.offers.any((o) => _plain(o.id) == want),
        )
        .firstOrNull;
  }

  /// Without the provider and vendor in front, letters and digits only.
  static String _plain(String id) =>
      id.split('/').last.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

  /// The full "Show in opencode" list after turning [model] on or off.
  /// Until the first choice ([modelsSet]) opencode gets every model.
  List<String> opencodeModels(
    List<String> current, {
    required bool modelsSet,
    required GpModel model,
    required bool show,
  }) {
    final base = modelsSet
        ? current
        : [for (final m in models) ...m.opencodeIds];
    return [
      for (final id in base)
        if (!model.opencodeIds.contains(id)) id,
      if (show) ...model.opencodeIds,
    ];
  }
}

class GpFamily {
  const GpFamily({
    required this.name,
    required this.requests,
    required this.models,
  });

  final String name;
  final int requests;
  final List<GpModel> models;
}

class GpModel {
  const GpModel({
    required this.key,
    required this.id,
    required this.name,
    this.requests = 0,
    this.pinned = false,
    this.popular = false,
    this.context = 0,
    this.maxOutput = 0,
    this.vision = false,
    this.offers = const [],
    this.next,
    this.because = '',
    this.unavailable = '',
    this.opencodeIds = const [],
    this.inOpencode = false,
  });

  factory GpModel.fromJson(Object? json) {
    final m = _map(json);
    return GpModel(
      key: _str(m['key']),
      id: _str(m['id']),
      name: _str(m['name']),
      requests: _int(m['requests']),
      pinned: _bool(m['pinned']),
      popular: _bool(m['popular']),
      context: _int(m['context']),
      maxOutput: _int(m['maxOutput']),
      vision: _bool(m['vision']),
      offers: [for (final o in _list(m['offers'])) GpOffer.fromJson(o)],
      next: GpNext.fromJson(m['next']),
      because: _str(m['because']),
      unavailable: _str(m['unavailable']),
      opencodeIds: _strings(m['opencodeIds']),
      inOpencode: _bool(m['inOpencode']),
    );
  }

  final String key;

  /// What a client writes.
  final String id;
  final String name;
  final int requests;

  /// Kept on top by the user.
  final bool pinned;

  /// Shown before "Show all models".
  final bool popular;

  /// Tokens; 0 = not published.
  final int context;
  final int maxOutput;
  final bool vision;
  final List<GpOffer> offers;

  /// The account the router would choose now, and why; null = none can
  /// serve it ([unavailable] says why).
  final GpNext? next;
  final String because;
  final String unavailable;
  final List<String> opencodeIds;
  final bool inOpencode;
}

/// One provider's offer of a model.
class GpOffer {
  const GpOffer({
    required this.provider,
    required this.id,
    this.build = '',
    this.free = false,
    this.price,
    this.cheapest = false,
    this.usable = false,
    this.why = '',
    this.monthlyUsd = 0,
    this.plans = const {},
    this.planShare = 0,
  });

  factory GpOffer.fromJson(Object? json) {
    final m = _map(json);
    return GpOffer(
      provider: _str(m['provider']),
      id: _str(m['id']),
      build: _str(m['build']),
      free: _bool(m['free']),
      price: m['price'] is Map ? GpPrice.fromJson(m['price']) : null,
      cheapest: _bool(m['cheapest']),
      usable: _bool(m['usable']),
      why: _str(m['why']),
      monthlyUsd: _num(m['monthlyUsd']),
      plans: {for (final e in _map(m['plans']).entries) e.key: _num(e.value)},
      planShare: _num(m['planShare']),
    );
  }

  /// opencode | commandcode | open-design.
  final String provider;

  /// With the provider in front: always goes there first.
  final String id;

  /// MMDD of a dated build ('' = none).
  final String build;
  final bool free;

  /// Null = the provider publishes none.
  final GpPrice? price;
  final bool cheapest;

  /// An account of this provider may serve it; else [why] not.
  final bool usable;
  final String why;

  /// What the plan allows: USD a month (Command Code), USD a month per plan
  /// (OpenCode Go), or the share of the price that counts (Open-Design).
  final double monthlyUsd;
  final Map<String, double> plans;
  final double planShare;

  /// "Dec 14" for the build 1214.
  String get buildDate {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final n = int.tryParse(build) ?? 0;
    final month = n ~/ 100;
    return month < 1 || month > 12 ? build : '${months[month - 1]} ${n % 100}';
  }
}

/// USD per 1M tokens, as GoProxy counts requests.
class GpPrice {
  const GpPrice({
    required this.input,
    required this.output,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.peakInput = 0,
    this.peakOutput = 0,
    this.long = const [],
  });

  factory GpPrice.fromJson(Object? json) {
    final m = _map(json);
    return GpPrice(
      input: _num(m['input']),
      output: _num(m['output']),
      cacheRead: _num(m['cacheRead']),
      cacheWrite: _num(m['cacheWrite']),
      peakInput: _num(m['peakInput']),
      peakOutput: _num(m['peakOutput']),
      long: [
        for (final l in _list(m['long']))
          (
            over: _int(_map(l)['over']),
            input: _num(_map(l)['input']),
            output: _num(_map(l)['output']),
          ),
      ],
    );
  }

  final double input;
  final double output;
  final double cacheRead;
  final double cacheWrite;

  /// 0 = no other price in peak hours.
  final double peakInput;
  final double peakOutput;

  /// Prices for requests over so many tokens.
  final List<({int over, double input, double output})> long;
}
