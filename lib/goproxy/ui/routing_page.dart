import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

/// GoProxy → More → Routing: pause, catalog refresh and per-model rules.
class RoutingPage extends StatefulWidget {
  const RoutingPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<RoutingPage> createState() => _RoutingPageState();
}

class _RoutingPageState extends State<RoutingPage> {
  bool _refreshing = false;

  GoProxyController get _gp => widget.controller;

  Future<void> _save(GpState s, List<GpRule> rules) async {
    final specific = rules.where((r) => r.model != '*').toList()
      ..sort((a, b) => a.model.compareTo(b.model));
    final all = [...specific, ...rules.where((r) => r.model == '*')];
    await gpCall(
      context,
      () => _gp.api.setRouting(
        rules: [for (final r in all) r.toJson()],
        preferred: s.preferred,
      ),
    );
    await _gp.refresh();
  }

  Future<void> _edit(GpState s, GpRule? rule) async {
    final result = await showDialog<GpRule>(
      context: context,
      builder: (_) => _RuleDialog(state: s, rule: rule),
    );
    if (result == null) return;
    final rules = [
      for (final r in s.rules)
        if (r.model != result.model && r.model != rule?.model) r,
      result,
    ];
    await _save(s, rules);
  }

  Future<void> _refreshCatalog() async {
    setState(() => _refreshing = true);
    final r = await gpCall(context, _gp.api.refreshModels);
    if (mounted) setState(() => _refreshing = false);
    if (r == null || !mounted) return;
    String part(String key, String label) {
      final p = r[key];
      if (p is! Map) return '';
      final models = p['models'];
      final n = models is List ? models.length : (p['count'] ?? 0);
      return '$label $n${p['error'] is String && (p['error'] as String).isNotEmpty ? ' (error)' : ''}';
    }

    gpSnack(
      context,
      'Catalog refreshed: ${[part('opencode', 'OpenCode'), part('open-design', 'Open-Design'), part('commandcode', 'Command Code')].where((x) => x.isNotEmpty).join(', ')}',
    );
    await _gp.refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Routing')),
    floatingActionButton: FloatingActionButton.extended(
      key: const Key('goproxy-add-rule'),
      onPressed: _gp.state == null ? null : () => _edit(_gp.state!, null),
      icon: const Icon(Icons.add),
      label: const Text('Add rule'),
    ),
    body: ListenableBuilder(
      listenable: _gp,
      builder: (context, _) {
        final s = _gp.state;
        if (s == null) return const Center(child: CircularProgressIndicator());
        final theme = Theme.of(context);
        return RefreshIndicator(
          onRefresh: _gp.refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            children: [
              SwitchListTile(
                key: const Key('goproxy-routing-page-switch'),
                title: const Text('Routing'),
                subtitle: Text(s.paused ? 'Paused — requests fail fast' : 'On'),
                value: !s.paused,
                onChanged: (on) async {
                  await gpCall(context, () => _gp.api.setRoutingPaused(!on));
                  await _gp.refresh();
                },
              ),
              ListTile(
                leading: _refreshing
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
                title: const Text('Refresh model catalog'),
                subtitle: const Text('Re-reads every provider (up to 90 s)'),
                onTap: _refreshing ? null : _refreshCatalog,
              ),
              Text(
                'Switch threshold ${((s.settings['switchThreshold'] as num?)?.toDouble() ?? 0.95).toStringAsFixed(2)} '
                '(Settings → Switching)',
                style: theme.textTheme.labelSmall,
              ),
              const GpSection('Rules'),
              if (s.rules.isEmpty)
                const Text(
                  'No rules: every model uses the global account order.',
                ),
              for (final r in s.rules)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: Key('goproxy-rule-${r.model}'),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(r.model == '*' ? 'Default (*)' : r.model),
                        ),
                        if (s.modelProtocols[r.model] != null)
                          gpChip(
                            s.modelProtocols[r.model]!,
                            theme.colorScheme.outline,
                          ),
                      ],
                    ),
                    subtitle: Text(
                      [
                        r.chain.isEmpty
                            ? 'global account order'
                            : r.chain.map(s.accountName).join(' → '),
                        for (final g in s.groups)
                          if (g.models.contains(r.model)) 'group ${g.name}',
                      ].join(' · '),
                    ),
                    onTap: () => _edit(s, r),
                    trailing: IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await gpConfirm(
                          context,
                          title: 'Delete rule',
                          body: '${r.model} goes back to the default order.',
                          ok: 'Delete',
                        )) {
                          await _save(s, [
                            for (final x in s.rules)
                              if (x.model != r.model) x,
                          ]);
                        }
                      },
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({required this.state, this.rule});

  final GpState state;
  final GpRule? rule;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late String _model =
      widget.rule?.model ??
      (widget.state.rules.any((r) => r.model == '*') ? '' : '*');
  late final List<String> _chain = [...?widget.rule?.chain];

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final models = ['*', ...s.models];
    return AlertDialog(
      title: Text(widget.rule == null ? 'New rule' : 'Edit rule'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (widget.rule?.model != '*')
              DropdownButtonFormField<String>(
                key: const Key('goproxy-rule-model'),
                initialValue: models.contains(_model) ? _model : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Model'),
                items: [
                  for (final m in models)
                    DropdownMenuItem(
                      value: m,
                      child: Text(m == '*' ? 'Default (*)' : m),
                    ),
                ],
                onChanged: (v) => setState(() => _model = v ?? _model),
              ),
            const SizedBox(height: 8),
            const Text(
              'Accounts in order (first tried first)',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            for (var i = 0; i < _chain.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: IconButton(
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() => _chain.removeAt(i)),
                ),
                title: Text(s.accountName(_chain[i])),
                trailing: IconButton(
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: i == 0
                      ? null
                      : () => setState(() {
                          final a = _chain.removeAt(i);
                          _chain.insert(i - 1, a);
                        }),
                ),
              ),
            for (final a in s.accounts.where((a) => !_chain.contains(a.id)))
              ListTile(
                key: Key('goproxy-rule-add-${a.id}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add_circle_outline),
                title: Text('${a.name} [${a.providerLabel}]'),
                onTap: () => setState(() => _chain.add(a.id)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('goproxy-rule-save'),
          onPressed: _model.isEmpty || _chain.isEmpty
              ? null
              : () => Navigator.of(
                  context,
                ).pop(GpRule(model: _model, chain: List.of(_chain))),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
