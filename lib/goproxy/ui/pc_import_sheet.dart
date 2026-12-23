import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/server_icon.dart';

/// Lets the user choose which of GoProxy's Remote PCs' web UIs and terminals
/// become servers, and imports them. Null: closed without an import.
///
/// [import] returns null when the user cancelled the password; the choice
/// then stays open, as it does when GoProxy says no.
Future<PcImportPlan?> showPcImportSheet(
  BuildContext context, {
  required Future<List<GpMachine>> Function() machines,
  required List<Server> Function() existing,
  required Future<PcImportPlan?> Function(
    BuildContext context,
    List<PcImportItem> chosen,
  )
  import,
}) => showModalBottomSheet<PcImportPlan>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) =>
      _PcImportSheet(machines: machines, existing: existing, import: import),
);

class _PcImportSheet extends StatefulWidget {
  const _PcImportSheet({
    required this.machines,
    required this.existing,
    required this.import,
  });

  final Future<List<GpMachine>> Function() machines;
  final List<Server> Function() existing;
  final Future<PcImportPlan?> Function(
    BuildContext context,
    List<PcImportItem> chosen,
  )
  import;

  @override
  State<_PcImportSheet> createState() => _PcImportSheetState();
}

class _PcImportSheetState extends State<_PcImportSheet> {
  List<GpMachine>? _machines;
  List<PcImportItem> _items = const [];

  /// Server ids of what is ticked.
  final _ticked = <String>{};
  bool _importing = false;
  String? _error;

  List<PcImportItem> get _chosen => [
    for (final i in _items)
      if (_ticked.contains(i.serverId)) i,
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final machines = await widget.machines();
      if (!mounted) return;
      setState(() {
        _machines = machines;
        _items = pcImportItems(machines, widget.existing());
        // A new terminal is only for who wants one; the rest is what the
        // import is for.
        _ticked.addAll([
          for (final i in _items)
            if (i.problem.isEmpty &&
                (i.present || i.kind != PcImportKind.terminal))
              i.serverId,
        ]);
      });
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _import() async {
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final plan = await widget.import(context, _chosen);
      if (!mounted) return;
      if (plan != null) return Navigator.of(context).pop(plan);
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final machines = _machines;
    final count = _chosen.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Import from GoProxy', style: theme.textTheme.titleLarge),
        ),
        Flexible(
          child: machines == null
              ? Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: _error == null
                        ? const CircularProgressIndicator()
                        : OutlinedButton(
                            key: const Key('pc-import-retry'),
                            onPressed: _load,
                            child: const Text('Try again'),
                          ),
                  ),
                )
              : machines.isEmpty
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                  child: Text(
                    'GoProxy has no Remote PCs yet. Add one in GoProxy > PCs.',
                  ),
                )
              : ListView(
                  shrinkWrap: true,
                  children: [for (final m in machines) ..._pc(theme, m)],
                ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              error,
              key: const Key('pc-import-error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_items.any((i) => i.present))
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              'A tick updates what codeview has already. Without one it stays '
              'as it is.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 20, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('pc-import-go'),
                onPressed: _importing || count == 0 ? null : _import,
                child: Text(
                  _importing
                      ? 'Importing…'
                      : count == 0
                      ? 'Import'
                      : 'Import $count',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _pc(ThemeData theme, GpMachine m) {
    final problem = pcImportProblem(m);
    final quiet = theme.colorScheme.onSurfaceVariant;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Row(
          children: [
            Flexible(
              child: Text(
                m.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: problem.isEmpty ? null : quiet,
                ),
              ),
            ),
            if (problem.isNotEmpty) ...[
              const SizedBox(width: 12),
              Text(
                problem,
                key: Key('pc-import-problem-${m.id}'),
                style: theme.textTheme.bodyMedium?.copyWith(color: quiet),
              ),
            ],
          ],
        ),
      ),
      for (final i in _items)
        if (i.machine.id == m.id)
          CheckboxListTile(
            key: Key('pc-import-${i.serverId}'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            value: _ticked.contains(i.serverId),
            onChanged: i.problem.isNotEmpty || _importing
                ? null
                : (on) => setState(
                    () => on == true
                        ? _ticked.add(i.serverId)
                        : _ticked.remove(i.serverId),
                  ),
            title: Text(switch (i.kind) {
              PcImportKind.opencode => 'opencode',
              PcImportKind.dsh => 'DSH',
              PcImportKind.terminal => 'Terminal',
            }),
            subtitle: i.problem.isNotEmpty
                ? Text(i.problem)
                : i.present
                ? const Text('already in codeview')
                : null,
            secondary: ServerIcon.ofType(switch (i.kind) {
              PcImportKind.opencode => ServerType.opencode,
              PcImportKind.dsh => ServerType.dsh,
              PcImportKind.terminal => ServerType.terminal,
            }, size: 32),
          ),
    ];
  }
}
