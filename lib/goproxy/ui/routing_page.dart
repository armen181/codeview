import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/model_picker.dart';

/// "Work, then Home, then your other accounts".
String _chainText(GpState s, GpRule r) =>
    r.chain.map(s.accountName).join(', then ') +
    (r.useOthers
        ? ', then your other accounts'
        : '. When ${r.chain.length == 1 ? 'it is' : 'these are'} out, '
              'requests wait or stop');

/// GoProxy → More → Routing: which account answers a request and why (the
/// router's own answer), the user's order, exceptions for single models,
/// and what happens when quota runs low.
class RoutingPage extends StatefulWidget {
  const RoutingPage({super.key, required this.controller, this.model});

  final GoProxyController controller;

  /// The model "Who is next?" starts with; null = the most used one.
  final String? model;

  @override
  State<RoutingPage> createState() => _RoutingPageState();
}

class _RoutingPageState extends State<RoutingPage>
    with GpWhileShown, GpLivePage {
  GpCatalog? _catalog;
  late String _model = widget.model ?? '';
  GpPreview? _preview;
  String? _error;
  int _asking = 0;

  GoProxyController get _gp => widget.controller;

  @override
  GoProxyController get liveController => _gp;

  /// Quotas change while the page is open: ask the router again.
  late final _live = GpAtMost(const Duration(seconds: 5), () {
    if (isShown) _ask();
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
    try {
      final catalog = await _gp.api.models();
      if (!mounted) return;
      final byUse = catalog.models
        ..sort((a, b) => b.requests.compareTo(a.requests));
      setState(() {
        _catalog = catalog;
        if (_model.isEmpty) _model = byUse.firstOrNull?.id ?? '';
      });
      await _ask();
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = gpOlder(e) ?? e.message);
    }
  }

  Future<void> _ask() async {
    if (_model.isEmpty) return;
    final n = ++_asking;
    _live.done();
    GpPreview? preview;
    String? error;
    try {
      preview = await _gp.api.routingPreview(_model);
    } on GoProxyException catch (e) {
      error = gpOlder(e) ?? e.message;
    }
    // Only the newest question counts.
    if (!mounted || n != _asking) return;
    setState(() {
      _error = error;
      if (preview != null) _preview = preview;
    });
  }

  /// Changes that are being saved. The buttons that start from the shown
  /// order or rules wait for them, or they would undo them.
  int _saving = 0;

  /// Runs a change, then shows what it did.
  Future<void> _do(Future<void> Function() call) async {
    setState(() => _saving++);
    try {
      await gpCall(context, call);
      await _gp.refresh();
    } finally {
      if (mounted) setState(() => _saving--);
    }
    if (mounted) await _ask();
  }

  /// Saves the rules as [change] makes them from the ones GoProxy has now.
  Future<void> _saveRules(
    List<GpRule> Function(List<GpRule> now) change, {
    String? first,
  }) async {
    final s = _gp.state;
    if (s == null) return;
    final rules = change(s.rules);
    await _do(
      () => _gp.api.setRouting(
        rules: [
          // The rule for all other models goes last.
          for (final r in rules.where((r) => r.model != '*')) r.toJson(),
          for (final r in rules.where((r) => r.model == '*')) r.toJson(),
        ],
        preferred: first ?? s.preferred,
      ),
    );
  }

  Future<void> _move(String id, int step) async {
    final ids = [for (final a in _gp.state!.accountsInOrder) a.id];
    final from = ids.indexOf(id);
    if (from < 0) return;
    ids.insert((from + step).clamp(0, ids.length - 1), ids.removeAt(from));
    await _do(() => _gp.api.setAccountOrder(ids));
  }

  Future<void> _set(String key, Object value) =>
      _do(() => _gp.api.saveSettings({key: value}));

  String _name(String model) => model == '*'
      ? 'All other models'
      : _catalog?.find(model)?.name ?? model.split('/').last;

  /// Whether two rules are for the same model, by any of its names.
  bool _same(String a, String b) {
    if (a == b) return true;
    if (a == '*' || b == '*') return false;
    final x = _catalog?.find(a);
    return x != null && x == _catalog?.find(b);
  }

  Future<void> _edit(GpState s, GpRule? rule) async {
    final catalog = _catalog;
    if (catalog == null) return;
    final result = await Navigator.of(context).push<GpRule>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _RulePage(
          state: s,
          catalog: catalog,
          rule: rule,
          nameOf: _name,
          sameModel: _same,
        ),
      ),
    );
    if (result == null) return;
    await _saveRules(
      (now) => [
        for (final r in now)
          if (!_same(r.model, result.model) &&
              (rule == null || !_same(r.model, rule.model)))
            r,
        result,
      ],
    );
  }

  Future<void> _remove(GpRule rule) async {
    if (!await gpConfirm(
      context,
      title: 'Remove this exception?',
      body:
          '${_name(rule.model)} then uses your order, like every other model.',
      ok: 'Remove',
    )) {
      return;
    }
    await _saveRules(
      (now) => [
        for (final r in now)
          if (!_same(r.model, rule.model)) r,
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Routing')),
    body: ListenableBuilder(
      listenable: _gp,
      builder: (context, _) {
        final s = _gp.state;
        if (s == null) {
          return GpWaiting(
            problem: _gp.error,
            onRetry: () async {
              await _gp.refresh();
              await _load();
            },
          );
        }
        return RefreshIndicator(
          onRefresh: () async {
            await _gp.refresh();
            await _load();
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
            children: [
              SwitchListTile(
                key: const Key('goproxy-routing-page-switch'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('Serve requests'),
                subtitle: Text(
                  s.paused ? 'Paused: all requests are refused' : 'On',
                ),
                value: !s.paused,
                onChanged: (on) => _do(() => _gp.api.setRoutingPaused(!on)),
              ),
              const GpSection('Who is next?'),
              ..._whoIsNext(context, s),
              const GpSection('My order'),
              ..._order(context, s),
              GpSection(
                'Exceptions for a model',
                trailing: TextButton.icon(
                  key: const Key('goproxy-add-rule'),
                  onPressed: _catalog == null ? null : () => _edit(s, null),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                ),
              ),
              ..._exceptions(context, s),
              const GpSection('When quota runs low'),
              ..._limits(context, s),
            ],
          ),
        );
      },
    ),
  );

  // ---- who is next ----------------------------------------------------------

  static const _states = {
    'next': ('next', Colors.green),
    'ready': ('ready', Colors.green),
    'over': ('nearly used up', Colors.amber),
    'unread': ('quota unknown', Colors.amber),
    'waiting': ('waiting', Colors.amber),
    'off': ('turned off', Colors.grey),
    'bad_key': ('key refused', Colors.red),
    'no_model': ('no such model', Colors.grey),
    'not_used': ('not used', Colors.grey),
  };

  List<Widget> _whoIsNext(BuildContext context, GpState s) {
    final theme = Theme.of(context);
    final p = _preview;
    final catalog = _catalog;
    return [
      if (catalog != null && _model.isNotEmpty)
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: const Key('goproxy-routing-model'),
            title: Text('A request for ${_name(_model)}'),
            trailing: const Icon(Icons.expand_more_rounded),
            onTap: () async {
              final picked = await gpPickModel(context, catalog);
              if (picked == null || !mounted) return;
              setState(() {
                _model = picked;
                _preview = null;
              });
              await _ask();
            },
          ),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(_error!),
        )
      else if (p == null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: s.accounts.isEmpty
              ? const Text('Add an account first.')
              : const Center(child: CircularProgressIndicator()),
        ),
      if (p != null && _error == null) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
          child: p.paused
              ? const Text(
                  'Goes nowhere: routing is paused, and requests are refused.',
                )
              : p.next == null
              ? Text('Nobody can serve it now. ${p.error}')
              : Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'goes to '),
                      TextSpan(
                        text: p.next!.accountName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(
                        text:
                            ' (${gpProviderLabel(p.next!.provider)})'
                            '${p.because.isEmpty ? '' : ', because ${p.because}'}.',
                      ),
                    ],
                  ),
                ),
        ),
        if (p.accounts.length > 1)
          for (final a in p.accounts)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(a.place > 0 ? '${a.place}' : '–'),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (a.state != 'next')
                          Text(a.because, style: theme.textTheme.labelSmall),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  gpChip(
                    _states[a.state]?.$1 ?? a.state,
                    _states[a.state]?.$2 ?? theme.colorScheme.outline,
                  ),
                ],
              ),
            ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Text(
            'This is for a new conversation. A running one stays on its '
            'account while that can serve: another account would have to read '
            'the whole conversation again.',
            style: theme.textTheme.labelSmall,
          ),
        ),
      ],
    ];
  }

  // ---- my order ---------------------------------------------------------------

  List<Widget> _order(BuildContext context, GpState s) {
    final accounts = s.accountsInOrder;
    return [
      if (s.settings['exactAccountOrder'] case final bool exact)
        RadioGroup<bool>(
          groupValue: exact,
          onChanged: (v) => _set('exactAccountOrder', v ?? exact),
          child: const Column(
            children: [
              RadioListTile(
                key: Key('goproxy-order-soon'),
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text('Use up what expires first (recommended)'),
                subtitle: Text(
                  'Your order says which provider goes first. Of its accounts, '
                  'the one whose quota resets first is used first, because '
                  'what is left of it is lost then.',
                ),
              ),
              RadioListTile(
                key: Key('goproxy-order-exact'),
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text('Exactly my order'),
                subtitle: Text(
                  'Always the first account in the list that has quota.',
                ),
              ),
            ],
          ),
        ),
      for (final (i, a) in accounts.indexed)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          horizontalTitleGap: 4,
          leading: IconButton(
            key: Key('goproxy-order-first-${a.id}'),
            tooltip: a.id == s.preferred
                ? 'Go back to the order'
                : 'Use first, before all others',
            isSelected: a.id == s.preferred,
            icon: const Icon(Icons.star_border_rounded),
            selectedIcon: Icon(
              Icons.star_rounded,
              color: Colors.amber.shade700,
            ),
            onPressed: _saving > 0
                ? null
                : () => _saveRules(
                    (now) => now,
                    first: a.id == s.preferred ? '' : a.id,
                  ),
          ),
          title: Text('${i + 1}. ${a.name}'),
          subtitle: Text(
            [
              a.providerLabel,
              if (!a.enabled) 'turned off',
              if (a.id == s.preferred) 'used first',
            ].join(' · '),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('goproxy-order-up-${a.id}'),
                tooltip: 'Move up',
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
                onPressed: i == 0 || _saving > 0 ? null : () => _move(a.id, -1),
              ),
              IconButton(
                key: Key('goproxy-order-down-${a.id}'),
                tooltip: 'Move down',
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onPressed: i == accounts.length - 1 || _saving > 0
                    ? null
                    : () => _move(a.id, 1),
              ),
            ],
          ),
        ),
    ];
  }

  // ---- exceptions ---------------------------------------------------------------

  List<Widget> _exceptions(BuildContext context, GpState s) {
    final groups = [
      for (final g in s.groups)
        if (g.enabled) g,
    ];
    // The rule for all other models last, as it is asked last.
    final rules = [
      ...s.rules.where((r) => r.model != '*'),
      ...s.rules.where((r) => r.model == '*'),
    ];
    return [
      if (rules.isEmpty && groups.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'None: every model uses your order. Add one to say which '
            'accounts a model uses.',
          ),
        ),
      for (final r in rules)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: Key('goproxy-rule-${r.model}'),
            title: Text(_name(r.model)),
            subtitle: Text('${_chainText(s, r)}.'),
            onTap: _catalog == null ? null : () => _edit(s, r),
            trailing: IconButton(
              key: Key('goproxy-rule-remove-${r.model}'),
              tooltip: 'Remove',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => _remove(r),
            ),
          ),
        ),
      for (final g in groups)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(
              g.models.isEmpty ? 'All models' : g.models.map(_name).join(', '),
            ),
            subtitle: Text(
              'Group “${g.name}”${g.paused ? ' (paused)' : ''}: '
              '${g.accounts.map(s.accountName).join(', ')}, then the accounts '
              'outside of groups. Change it under Accounts.',
            ),
          ),
        ),
    ];
  }

  // ---- when quota runs low --------------------------------------------------------

  List<Widget> _limits(BuildContext context, GpState s) {
    final wait = (s.settings['quotaWaitHours'] as num?)?.toInt() ?? 12;
    final hours = {0, 1, 3, 6, 12, 24, 72, wait}.toList()..sort();
    return [
      _Threshold(
        value: (s.settings['switchThreshold'] as num?)?.toDouble() ?? 0.8,
        onSaved: (v) => _set('switchThreshold', v),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          'Once one of its limits (5 hours, week or month) is used up to this '
          'point, an account gets no new conversations. It is used again when '
          'no other account is left.',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
      if (s.settings['crossProviderFailover'] case final bool cross)
        SwitchListTile(
          key: const Key('goproxy-cross-provider'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Other providers may help out'),
          subtitle: const Text(
            'For a model name that starts with a provider, such as '
            'commandcode/…: when none of its accounts can serve, another '
            'provider that has the model answers.',
          ),
          value: cross,
          onChanged: (v) => _set('crossProviderFailover', v),
        ),
      const SizedBox(height: 12),
      GpChoice<int>(
        key: const Key('goproxy-quota-wait'),
        label: 'When all accounts are out of quota',
        border: const OutlineInputBorder(),
        value: wait,
        options: {
          for (final h in hours)
            h: h == 0
                ? 'Answer at once (do not wait)'
                : 'Wait up to ${h == 1 ? '1 hour' : '$h hours'}'
                      '${h == 12 ? ' (default)' : ''}',
        },
        onPicked: (v) => _set('quotaWaitHours', v),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Text(
          'opencode’s reply waits until the first account is back, shows '
          'when, and then continues by itself. A longer wait is answered at '
          'once with the reset time.',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    ];
  }
}

class _Threshold extends StatefulWidget {
  const _Threshold({required this.value, required this.onSaved});

  final double value;
  final Future<void> Function(double value) onSaved;

  @override
  State<_Threshold> createState() => _ThresholdState();
}

class _ThresholdState extends State<_Threshold> {
  /// While dragged, and until that is saved; null = the saved value.
  double? _drag;
  int _saves = 0;

  Future<void> _save(double value) async {
    final mine = ++_saves;
    setState(() => _drag = value);
    try {
      await widget.onSaved(double.parse(value.toStringAsFixed(2)));
    } finally {
      // Moved again meanwhile: that one counts.
      if (mounted && mine == _saves) setState(() => _drag = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = (_drag ?? widget.value).clamp(0.5, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Change to another account at ${(v * 100).round()}%'),
        ),
        Slider(
          key: const Key('goproxy-threshold'),
          value: v,
          min: 0.5,
          divisions: 50,
          onChanged: (x) => setState(() {
            _drag = x;
            _saves++;
          }),
          onChangeEnd: _save,
        ),
      ],
    );
  }
}

/// A new or an existing exception: the model, its accounts in order, and
/// what happens when these are out.
class _RulePage extends StatefulWidget {
  const _RulePage({
    required this.state,
    required this.catalog,
    required this.nameOf,
    required this.sameModel,
    this.rule,
  });

  final GpState state;
  final GpCatalog catalog;
  final GpRule? rule;
  final String Function(String) nameOf;
  final bool Function(String, String) sameModel;

  @override
  State<_RulePage> createState() => _RulePageState();
}

class _RulePageState extends State<_RulePage> {
  late String _model = widget.rule?.model ?? '';
  late final List<String> _chain = [...?widget.rule?.chain];
  late bool _others = widget.rule?.useOthers ?? true;

  /// The provider of [a] has no such model.
  bool _lacks(GpAccount a) {
    final m = _model.isEmpty || _model == '*'
        ? null
        : widget.catalog.find(_model);
    return m != null && m.offers.every((o) => o.provider != a.provider);
  }

  void _save() => Navigator.of(context).pop(
    GpRule(
      // Without the provider in front it counts for every name of the model.
      model: widget.rule != null || _model == '*'
          ? _model
          : _model.split('/').last,
      chain: _chain,
      useOthers: _others,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final theme = Theme.of(context);
    final ready = _model.isNotEmpty && _chain.isNotEmpty;
    final replaces =
        widget.rule == null &&
        _model.isNotEmpty &&
        s.rules.any((r) => widget.sameModel(r.model, _model));
    // The chosen accounts first, in their order; one that was deleted since
    // can still be taken out.
    final rows = [
      for (final id in _chain) (id, s.accounts.where((a) => a.id == id)),
      for (final a in s.accountsInOrder)
        if (!_chain.contains(a.id)) (a.id, [a]),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rule == null ? 'New exception' : 'Exception'),
        actions: [
          TextButton(
            key: const Key('goproxy-rule-save'),
            onPressed: ready ? _save : null,
            child: const Text('Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 32),
        children: [
          const GpSection('Model'),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: const Key('goproxy-rule-model'),
              title: Text(_model.isEmpty ? 'Choose…' : widget.nameOf(_model)),
              trailing: widget.rule == null
                  ? const Icon(Icons.expand_more_rounded)
                  : null,
              onTap: widget.rule != null
                  ? null
                  : () async {
                      final picked = await gpPickModel(
                        context,
                        widget.catalog,
                        everyOther: true,
                      );
                      if (picked != null) setState(() => _model = picked);
                    },
            ),
          ),
          const GpSection('Use these accounts, top first'),
          for (final (i, (id, found)) in rows.indexed)
            CheckboxListTile(
              key: Key('goproxy-rule-pick-$id'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: i < _chain.length,
              title: Text(
                '${i < _chain.length ? '${i + 1}. ' : ''}${s.accountName(id)}',
              ),
              subtitle: Text(
                found.isEmpty
                    ? 'no longer exists'
                    : [
                        found.first.providerLabel,
                        if (!found.first.enabled) 'turned off',
                        if (_lacks(found.first)) 'does not have this model',
                      ].join(' · '),
              ),
              secondary: i == 0 || i >= _chain.length
                  ? null
                  : IconButton(
                      tooltip: 'Move up',
                      icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      onPressed: () => setState(
                        () => _chain.insert(i - 1, _chain.removeAt(i)),
                      ),
                    ),
              onChanged: (on) => setState(
                () => on ?? false ? _chain.add(id) : _chain.remove(id),
              ),
            ),
          const GpSection('When these are out of quota'),
          RadioGroup<bool>(
            groupValue: _others,
            onChanged: (v) => setState(() => _others = v ?? _others),
            child: const Column(
              children: [
                RadioListTile(
                  key: Key('goproxy-rule-others'),
                  contentPadding: EdgeInsets.zero,
                  value: true,
                  title: Text('Use my other accounts'),
                  subtitle: Text('The work goes on, in your order.'),
                ),
                RadioListTile(
                  key: Key('goproxy-rule-stop'),
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  title: Text('Stop'),
                  subtitle: Text(
                    'Only these accounts may serve it. Requests wait for '
                    'their quota, or are refused.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            [
              if (_chain.isEmpty)
                'Choose at least one account.'
              else
                '${_model.isEmpty ? 'This model' : widget.nameOf(_model)}: '
                    '${_chainText(s, GpRule(model: _model, chain: _chain, useOthers: _others))}.',
              if (replaces) 'This replaces the exception it has now.',
            ].join(' '),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
