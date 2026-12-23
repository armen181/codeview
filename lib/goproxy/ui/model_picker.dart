import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_models.dart';

/// The models as cards or rows, by family. While [query] is empty only the
/// popular ones, unless [all]; a search looks at every model.
List<(GpFamily, List<GpModel>)> gpShownModels(
  GpCatalog catalog, {
  String query = '',
  bool all = false,
}) {
  final q = query.trim().toLowerCase();
  bool shown(GpFamily f, GpModel m) => q.isEmpty
      ? all || m.popular
      : [
          f.name,
          m.name,
          m.id,
          for (final o in m.offers) o.id,
        ].any((s) => s.toLowerCase().contains(q));
  return [
    for (final f in catalog.families)
      if (f.models.where((m) => shown(f, m)).toList() case final models
          when models.isNotEmpty)
        (f, models),
  ];
}

/// Asks for one model. [everyOther] offers "All other models" (`*`). Null =
/// closed without a choice.
Future<String?> gpPickModel(
  BuildContext context,
  GpCatalog catalog, {
  bool everyOther = false,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _ModelPicker(catalog: catalog, everyOther: everyOther),
);

class _ModelPicker extends StatefulWidget {
  const _ModelPicker({required this.catalog, required this.everyOther});

  final GpCatalog catalog;
  final bool everyOther;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = gpShownModels(widget.catalog, query: _query, all: true);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                key: const Key('goproxy-pick-search'),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search all models',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  if (widget.everyOther && _query.isEmpty)
                    ListTile(
                      key: const Key('goproxy-pick-every-other'),
                      title: const Text('All other models'),
                      subtitle: const Text('Without an exception of their own'),
                      onTap: () => Navigator.of(context).pop('*'),
                    ),
                  for (final (family, models) in shown) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Text(
                        family.name,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    for (final m in models)
                      ListTile(
                        dense: true,
                        title: Text(m.name),
                        onTap: () => Navigator.of(context).pop(m.id),
                      ),
                  ],
                  if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No model matches.'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
