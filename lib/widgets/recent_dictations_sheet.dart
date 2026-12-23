import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/speech/recent_dictations.dart';

/// Opens the "Recent dictations" sheet. [onInsert] gets the text the user
/// picked; the sheet is closed by then.
Future<void> showRecentDictations(
  BuildContext context, {
  required RecentDictations recent,
  required void Function(String text) onInsert,
}) async {
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: SafeArea(
        child: RecentDictationsList(
          recent: recent,
          onInsert: (text) => Navigator.of(context).pop(text),
        ),
      ),
    ),
  );
  if (picked != null) onInsert(picked);
}

/// The last recognized texts, newest first, each with Insert and Copy.
class RecentDictationsList extends StatelessWidget {
  const RecentDictationsList({
    super.key,
    required this.recent,
    required this.onInsert,
  });

  final RecentDictations recent;
  final void Function(String text) onInsert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListenableBuilder(
      listenable: recent,
      builder: (context, _) {
        final entries = recent.entries;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Recent dictations',
                          style: theme.textTheme.titleMedium,
                        ),
                        Text('Kept until the app closes.', style: muted),
                      ],
                    ),
                  ),
                  if (entries.isNotEmpty)
                    TextButton(
                      key: const Key('recent-dictations-clear'),
                      onPressed: recent.clear,
                      child: const Text('Clear'),
                    ),
                ],
              ),
            ),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                child: Text('Nothing dictated yet.', style: muted),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  itemBuilder: (context, i) => _Entry(
                    key: ValueKey(entries[i]),
                    entry: entries[i],
                    onInsert: onInsert,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Entry extends StatefulWidget {
  const _Entry({super.key, required this.entry, required this.onInsert});

  final RecentDictation entry;
  final void Function(String text) onInsert;

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  bool _copied = false;

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.entry.text));
    setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.entry.text;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(widget.entry.at),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 20, right: 8),
      title: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
      subtitle: Text(time),
      onTap: () => widget.onInsert(text),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: _copied ? 'Copied' : 'Copy',
            icon: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded),
            onPressed: _copy,
          ),
          IconButton(
            tooltip: 'Insert',
            icon: const Icon(Icons.keyboard_return_rounded),
            onPressed: () => widget.onInsert(text),
          ),
        ],
      ),
    );
  }
}
