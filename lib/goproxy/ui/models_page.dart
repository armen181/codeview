import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/model_picker.dart';
import 'package:codeview/goproxy/ui/routing_page.dart';

/// "$0.60", "$0.0028": a price as published.
String _price(double v) {
  var s = v.toStringAsFixed(4);
  while (s.endsWith('0') && s.length - s.indexOf('.') > 3) {
    s = s.substring(0, s.length - 1);
  }
  return '\$$s';
}

String _inOut(double input, double output) =>
    '${_price(input)} in · ${_price(output)} out';

/// 262144 → "262k", 1000000 → "1M".
String _tokens(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(n % 1000000 == 0 ? 0 : 1)}M'
    : '${(n / 1000).round()}k';

String _priceText(GpOffer o) => o.free
    ? 'free'
    : o.price == null
    ? 'no price published'
    : _inOut(o.price!.input, o.price!.output);

/// GoProxy → More → Models: every model once, the most used first, with each
/// provider's price and the account that is next (GoProxy's own list).
class ModelsPage extends StatefulWidget {
  const ModelsPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> with GpWhileShown, GpLivePage {
  GpCatalog? _catalog;
  String? _error;
  String _search = '';
  bool _all = false;
  bool _refreshing = false;

  GoProxyController get _gp => widget.controller;

  @override
  GoProxyController get liveController => _gp;

  /// The next account changes with the quotas.
  late final _live = GpAtMost(const Duration(seconds: 10), () {
    if (isShown) _load();
  });

  @override
  void initState() {
    super.initState();
    _gp.addListener(_live.call);
  }

  @override
  void onShown() {
    super.onShown();
    _load();
  }

  @override
  void dispose() {
    _gp.removeListener(_live.call);
    _live.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _live.done();
    try {
      final catalog = await _gp.api.models();
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _error = null;
      });
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = gpOlder(e) ?? e.message);
    }
  }

  Future<void> _refreshLists() async {
    setState(() => _refreshing = true);
    final r = await gpCall(context, _gp.api.refreshModels);
    if (!mounted) return;
    setState(() => _refreshing = false);
    if (r == null) return;
    final failed = [
      for (final (key, name) in const [
        ('opencode', 'OpenCode Go'),
        ('commandcode', 'Command Code'),
        ('open-design', 'Open-Design'),
      ])
        if (r[key] case {'error': final String e} when e.isNotEmpty) name,
    ];
    gpSnack(
      context,
      failed.isEmpty
          ? 'The lists are up to date'
          : 'No new list from ${failed.join(', ')}: the last one is kept',
    );
    await _load();
  }

  Future<void> _pin(GpModel m) async {
    await gpCall(context, () => _gp.api.pinModel(m.id, pinned: !m.pinned));
    await _load();
  }

  /// Turns [m] on or off in the list opencode gets. Reads the list first:
  /// it is saved as a whole. False = not saved.
  Future<bool> _show(GpModel m, bool show) async {
    final catalog = _catalog;
    if (catalog == null) return false;
    final saved = await gpCall(context, () async {
      final settings = await _gp.api.settings();
      final oc = settings['opencode'] is Map
          ? (settings['opencode'] as Map).cast<String, Object?>()
          : const <String, Object?>{};
      return _gp.api.saveSettings({
        'opencode': {
          'publicURL': oc['publicURL'] ?? '',
          'providerID': oc['providerID'] ?? '',
          'workspaceName': oc['workspaceName'] ?? '',
          'models': catalog.opencodeModels(
            [
              if (oc['models'] is List)
                for (final id in oc['models'] as List)
                  if (id is String) id,
            ],
            modelsSet: oc['modelsSet'] == true,
            model: m,
            show: show,
          ),
          'modelsSet': true,
        },
      });
    });
    await _load();
    return saved != null;
  }

  Future<void> _open(GpModel m) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _ModelDetailPage(controller: _gp, model: m, onShow: _show),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Models'),
        actions: [
          IconButton(
            key: const Key('goproxy-refresh-lists'),
            tooltip: 'Refresh the lists',
            onPressed: _refreshing ? null : _refreshLists,
            icon: _refreshing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: catalog == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : GpEmpty(_error!, onRetry: _load),
            )
          : RefreshIndicator(onRefresh: _load, child: _list(theme, catalog)),
    );
  }

  Widget _list(ThemeData theme, GpCatalog catalog) {
    final shown = gpShownModels(catalog, query: _search, all: _all);
    final total = catalog.models.length;
    final count = shown.fold(0, (n, f) => n + f.$2.length);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        GpKeepAlive(
          child: TextField(
            key: const Key('goproxy-models-search'),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search all models',
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'USD per 1M tokens, as GoProxy counts it. Most used in the last '
            '${catalog.days} days first.',
            style: theme.textTheme.labelSmall,
          ),
        ),
        if (_error != null)
          GpBanner(
            _error!,
            color: theme.colorScheme.error,
            icon: Icons.cloud_off_rounded,
          ),
        for (final (family, models) in shown) ...[
          GpSection(
            family.name,
            trailing: family.requests == 0
                ? null
                : Text(
                    '${fmtCount(family.requests)} requests',
                    style: theme.textTheme.labelSmall,
                  ),
          ),
          for (final m in models)
            _ModelCard(model: m, onOpen: () => _open(m), onPin: () => _pin(m)),
        ],
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              total == 0
                  ? 'No models yet. Add an account first, then refresh the '
                        'lists.'
                  : 'No model matches.',
            ),
          ),
        if (_search.trim().isEmpty && (_all || count < total))
          Center(
            child: OutlinedButton(
              key: const Key('goproxy-models-all'),
              onPressed: () => setState(() => _all = !_all),
              child: Text(
                _all ? 'Show only the most used' : 'Show all $total models',
              ),
            ),
          ),
      ],
    );
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({
    required this.model,
    required this.onOpen,
    required this.onPin,
  });

  final GpModel model;
  final VoidCallback onOpen;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall;
    final m = model;
    final facts = [
      if (m.context > 0) '${_tokens(m.context)} context',
      if (m.maxOutput > 0) '${_tokens(m.maxOutput)} output',
      if (m.vision) 'images',
      if (m.requests > 0) '${fmtCount(m.requests)} requests',
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 0, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      m.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    key: Key('goproxy-pin-${m.key}'),
                    tooltip: m.pinned
                        ? 'Do not keep on top'
                        : 'Always show first',
                    isSelected: m.pinned,
                    onPressed: onPin,
                    icon: const Icon(Icons.star_border_rounded),
                    selectedIcon: Icon(
                      Icons.star_rounded,
                      color: Colors.amber.shade700,
                    ),
                  ),
                ],
              ),
              if (facts.isNotEmpty) Text(facts.join(' · '), style: small),
              for (final o in m.offers) _offer(context, o),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text.rich(
                  TextSpan(
                    children: m.next == null
                        ? [
                            TextSpan(
                              text: 'No account can serve it now. ',
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                            TextSpan(text: m.unavailable),
                          ]
                        : [
                            TextSpan(
                              text: '→ ${m.next!.accountName}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (m.because.isNotEmpty)
                              TextSpan(text: ' · ${m.because}'),
                          ],
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _offer(BuildContext context, GpOffer o) {
    final theme = Theme.of(context);
    final p = o.price;
    final note = [
      if (!o.usable) o.why,
      if (o.usable && o.build.isNotEmpty) 'build of ${o.buildDate}',
      if (o.usable && p != null && p.peakInput > 0)
        'peak hours ${_inOut(p.peakInput, p.peakOutput)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 6, right: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              gpChip(
                gpProviderLabel(o.provider),
                o.usable
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
              ),
              Text(_priceText(o), style: theme.textTheme.bodySmall),
              if (o.cheapest) gpChip('cheapest', Colors.green.shade600),
            ],
          ),
          if (note.isNotEmpty) Text(note, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

/// One model: how to use it, who is next, and each provider's offer.
class _ModelDetailPage extends StatefulWidget {
  const _ModelDetailPage({
    required this.controller,
    required this.model,
    required this.onShow,
  });

  final GoProxyController controller;
  final GpModel model;
  final Future<bool> Function(GpModel, bool) onShow;

  @override
  State<_ModelDetailPage> createState() => _ModelDetailPageState();
}

class _ModelDetailPageState extends State<_ModelDetailPage> {
  late bool _shown = widget.model.inOpencode;

  Widget _copy(String label, String value) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: Text(value),
    trailing: const Icon(Icons.copy_rounded, size: 18),
    onTap: () {
      Clipboard.setData(ClipboardData(text: value));
      gpSnack(context, 'Copied');
    },
  );

  /// The proxy's address, with the port GoProxy says it has.
  String _proxyUrl() {
    final url = Uri.parse(widget.controller.connection.proxyUrl);
    final port = widget.controller.state?.settings['proxyPort'];
    return '${port is int && port > 0 ? url.replace(port: port) : url}';
  }

  Widget _fact(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 12),
        Expanded(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    return Scaffold(
      appBar: AppBar(title: Text(m.name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          const GpSection('Next request'),
          Text(
            m.next == null
                ? 'No account can serve it now. ${m.unavailable}'
                : 'Goes to ${m.next!.accountName}, because ${m.because}.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      RoutingPage(controller: widget.controller, model: m.id),
                ),
              ),
              child: const Text('Every account in order, and why'),
            ),
          ),
          const GpSection('Use it'),
          _copy('Model', m.id),
          _copy('Base URL', '${_proxyUrl()}/v1'),
          SwitchListTile(
            key: const Key('goproxy-show-in-opencode'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Show in opencode'),
            value: _shown,
            onChanged: (v) async {
              setState(() => _shown = v);
              final saved = await widget.onShow(m, v);
              if (!saved && mounted) setState(() => _shown = !v);
            },
          ),
          for (final o in m.offers) ..._offer(o),
        ],
      ),
    );
  }

  List<Widget> _offer(GpOffer o) {
    final p = o.price;
    final plans = o.plans.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return [
      GpSection(gpProviderLabel(o.provider)),
      if (!o.usable) Text('Not used: ${o.why}.'),
      _copy('This provider first', o.id),
      _fact('Price', '${_priceText(o)}${o.cheapest ? ' (cheapest)' : ''}'),
      if (p != null && !o.free) ...[
        if (p.cacheRead > 0)
          _fact(
            'Cached input',
            '${_price(p.cacheRead)} read'
                '${p.cacheWrite > 0 ? ' · ${_price(p.cacheWrite)} write' : ''}',
          ),
        if (p.peakInput > 0)
          _fact('In peak hours', _inOut(p.peakInput, p.peakOutput)),
        for (final l in p.long)
          _fact('Over ${_tokens(l.over)} tokens', _inOut(l.input, l.output)),
      ],
      if (o.monthlyUsd > 0)
        _fact(
          'Your plan allows',
          '${_price(o.monthlyUsd)} a month for this model',
        ),
      if (plans.isNotEmpty)
        _fact(
          'Allowed a month',
          plans.map((e) => '${_price(e.value)} (${e.key})').join(' · '),
        ),
      if (o.planShare > 0)
        _fact(
          'Counts against the plan',
          '${(o.planShare * 100).round()}% of the price',
        ),
      if (o.build.isNotEmpty) _fact('Build', 'of ${o.buildDate}'),
    ];
  }
}
