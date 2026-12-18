import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/goproxy/goproxy_catalog.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

String _price(double? v) => v == null ? '—' : '\$${v.toStringAsFixed(2)}';

enum _Pane { best, opencode, commandcode, openDesign }

/// GoProxy → More → Models: catalogs, best price and "Show in opencode".
class ModelsPage extends StatefulWidget {
  const ModelsPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> {
  _Pane _pane = _Pane.best;
  String _search = '';
  Map<String, Object?>? _opencode;

  GoProxyController get _gp => widget.controller;

  @override
  void initState() {
    super.initState();
    _loadOpencode();
  }

  Future<void> _loadOpencode() async {
    final s = await gpCall(context, _gp.api.settings);
    if (s == null || !mounted) return;
    setState(
      () => _opencode = s['opencode'] is Map
          ? (s['opencode'] as Map).cast<String, Object?>()
          : <String, Object?>{},
    );
  }

  List<String> get _shown => [
    if (_opencode?['models'] is List)
      for (final m in _opencode!['models'] as List)
        if (m is String) m,
  ];

  bool get _modelsSet => _opencode?['modelsSet'] == true;

  Future<void> _toggle(List<CatalogRow> rows, CatalogRow row, bool show) async {
    final oc = _opencode;
    if (oc == null) return;
    final next = toggleOpencodeModels(
      rows,
      current: _shown,
      modelsSet: _modelsSet,
      row: row,
      show: show,
    );
    final saved = await gpCall(
      context,
      () => _gp.api.saveSettings({
        'opencode': {
          'publicURL': oc['publicURL'] ?? '',
          'providerID': oc['providerID'] ?? '',
          'workspaceName': oc['workspaceName'] ?? '',
          'models': next,
          'modelsSet': true,
        },
      }),
    );
    if (saved != null) await _loadOpencode();
  }

  bool _inPane(CatalogRow r) => switch (_pane) {
    _Pane.best => true,
    _Pane.opencode => r.oc != null,
    _Pane.commandcode => r.cc != null,
    _Pane.openDesign => r.od != null,
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Models')),
    body: ListenableBuilder(
      listenable: _gp,
      builder: (context, _) {
        final s = _gp.state;
        if (s == null) return const Center(child: CircularProgressIndicator());
        final rows = buildCatalogRows(s.raw);
        final q = _search.toLowerCase();
        final visible = [
          for (final r in rows)
            if (_inPane(r) &&
                (q.isEmpty ||
                    r.name.toLowerCase().contains(q) ||
                    r.ids.any((id) => id.toLowerCase().contains(q))))
              r,
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<_Pane>(
                segments: const [
                  ButtonSegment(value: _Pane.best, label: Text('Best price')),
                  ButtonSegment(
                    value: _Pane.opencode,
                    label: Text('OpenCode Go'),
                  ),
                  ButtonSegment(
                    value: _Pane.commandcode,
                    label: Text('Command Code'),
                  ),
                  ButtonSegment(
                    value: _Pane.openDesign,
                    label: Text('Open-Design'),
                  ),
                ],
                selected: {_pane},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _pane = v.first),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('goproxy-models-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search name or id',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _search = v.trim()),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '${visible.length} models · tick "opencode" to list a model '
                'in opencode${_modelsSet ? '' : ' (now: all are listed)'}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            for (final r in visible)
              _ModelRow(
                row: r,
                state: s,
                shown: _opencode == null
                    ? null
                    : isShownInOpencode(r, _shown, modelsSet: _modelsSet),
                onShow: (v) => _toggle(rows, r, v),
              ),
          ],
        );
      },
    ),
  );
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.row,
    required this.state,
    required this.shown,
    required this.onShow,
  });

  final CatalogRow row;
  final GpState state;
  final bool? shown;
  final ValueChanged<bool> onShow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final winner = row.winner;
    final rule = state.rules
        .where((r) => row.ids.contains(r.model))
        .firstOrNull;
    Widget offer(CatalogOffer o, String label) {
      final win = winner == o.provider;
      final lose = winner != null && !win && o.priced;
      return Text(
        '$label  in ${_price(o.input)} · out ${_price(o.output)}'
        '${o.cacheRead == null ? '' : ' · cache ${_price(o.cacheRead)}'}'
        '${o.multiplier == null ? '' : ' · ×${o.multiplier} credits'}'
        '${o.inGoPlan == null ? '' : (o.inGoPlan! ? ' · in your Go plan' : ' · not in Go plan')}',
        style: TextStyle(
          fontSize: 12,
          fontWeight: win ? FontWeight.w700 : null,
          decoration: lose ? TextDecoration.lineThrough : null,
          color: lose ? scheme.onSurfaceVariant : null,
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _detail(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          row.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (winner != null)
                          gpChip(
                            'best: ${gpProviderLabel(winner)}',
                            Colors.green.shade600,
                          ),
                        if (row.contextWindow > 0)
                          gpChip(
                            '${fmtCount(row.contextWindow)} ctx',
                            scheme.outline,
                          ),
                        if (row.vision) gpChip('vision', scheme.outline),
                      ],
                    ),
                    if (row.oc != null) offer(row.oc!, 'OC'),
                    if (row.cc != null) offer(row.cc!, 'CC'),
                    if (row.od != null) offer(row.od!, 'OD'),
                    Text(
                      rule == null
                          ? 'route: global order (*)'
                          : 'pinned → ${rule.chain.map(state.accountName).join(' → ')}',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              if (shown != null)
                Column(
                  children: [
                    Checkbox(
                      key: Key('goproxy-show-${row.key}'),
                      value: shown,
                      onChanged: (v) => onShow(v ?? false),
                    ),
                    Text('opencode', style: theme.textTheme.labelSmall),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _detail(BuildContext context) {
    final port = state.proxyPort;
    final o = row.oc ?? row.cc ?? row.od;
    if (o == null) return;
    final scoped = row.oc != null
        ? 'opencode-go/${row.oc!.id}'
        : (row.cc?.id ?? row.od!.id);
    final base = row.oc != null
        ? 'opencode-go'
        : row.cc != null
        ? 'commandcode'
        : 'open-design';
    final snippet =
        '{\n  "provider": {\n    "goproxy": {\n'
        '      "npm": "@ai-sdk/openai-compatible",\n'
        '      "options": { "baseURL": "http://127.0.0.1:$port/$base/v1" },\n'
        '      "models": { "${o.id.split('/').last}": {} }\n    }\n  }\n}';
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(row.name),
        content: SingleChildScrollView(
          child: SelectableText(
            [
              'Scoped id: $scoped',
              if (row.oc?.protocol.isNotEmpty ?? false)
                'Protocol: ${row.oc!.protocol}',
              if (row.contextWindow > 0)
                'Context: ${fmtCount(row.contextWindow)} tokens',
              'Vision: ${row.vision ? 'yes' : 'no'}',
              if (row.oc != null && row.oc!.tiers.isNotEmpty)
                'Tiers:\n${row.oc!.tiers.map((t) => '  ${t['label'] ?? ''}: in ${_price((t['in'] as num?)?.toDouble())} · out ${_price((t['out'] as num?)?.toDouble())}').join('\n')}',
              'Base URL: http://127.0.0.1:$port/v1',
              'opencode:\n$snippet',
              'Auth: ${state.proxyTokenSet ? 'Bearer <proxy or user token>' : 'none needed'}',
            ].join('\n\n'),
            style: const TextStyle(fontSize: 12.5),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: snippet));
              gpSnack(context, 'Copied');
            },
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Copy config'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
