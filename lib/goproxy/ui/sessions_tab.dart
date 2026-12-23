import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/goproxy_pause_hours.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

Duration get _offset => DateTime.now().timeZoneOffset;

/// blocked → waiting → working (seen within 10 min) → idle.
String sessionStatus(GpSession s, DateTime now) {
  if (s.blocked) return 'blocked';
  if (s.waiting) return 'waiting';
  if (s.lastSeen != null && now.difference(s.lastSeen!).inMinutes < 10) {
    return 'working';
  }
  return 'idle';
}

/// GoProxy → Sessions: the web UI's Sessions page.
class SessionsTab extends StatefulWidget {
  const SessionsTab({
    super.key,
    required this.controller,
    this.refreshEvery = const Duration(seconds: 15),
  });

  final GoProxyController controller;
  final Duration refreshEvery;

  @override
  State<SessionsTab> createState() => _SessionsTabState();
}

class _SessionsTabState extends State<SessionsTab> with GpWhileShown {
  GpSessions? _sessions;
  String? _error;
  final Set<String> _openSubagents = {};

  GoProxyClient get _api => widget.controller.api;

  @override
  List<GpRead> get reads => [(every: widget.refreshEvery, read: _load)];

  Future<void> _load() async {
    try {
      final sessions = await _api.sessions();
      if (mounted) {
        setState(() {
          _sessions = sessions;
          _error = null;
        });
      }
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _run(Future<void> Function() call) async {
    await gpCall(context, call);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sessions = _sessions;
    final roots = [
      for (final s in sessions?.items ?? const <GpSession>[])
        if (s.parentId.isEmpty ||
            !(sessions!.items.any((p) => p.id == s.parentId)))
          s,
    ];
    final schedule = sessions == null
        ? ''
        : describeLocalWindows(
            utcToLocalWindows(sessions.peakWindows, offset: _offset),
          );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          if (_error != null)
            GpBanner(_error!, color: scheme.error, icon: Icons.cloud_off),
          if (sessions == null && _error == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (sessions != null) ...[
            GpBanner(
              sessions.peakActive
                  ? 'Peak hours now'
                        '${sessions.peakWindowEnd == null ? '' : ' until ${fmtUntil(sessions.peakWindowEnd!)}'}'
                        ' — paused sessions wait until they end.'
                  : 'Off-peak'
                        '${sessions.peakNextStart == null ? '' : ' · next peak ${fmtUntil(sessions.peakNextStart!)}'}'
                        '${schedule.isEmpty ? '' : '\nPeak hours: $schedule'}',
              color: sessions.peakActive
                  ? Colors.amber.shade700
                  : Colors.green.shade600,
              icon: Icons.schedule_rounded,
            ),
            SwitchListTile(
              key: const Key('goproxy-sessions-default-pause'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause new sessions in peak hours'),
              value: sessions.pauseNewSessions,
              onChanged: (v) =>
                  _run(() => _api.setSessionDefaults(pauseNewSessions: v)),
            ),
            if (roots.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No sessions yet.'),
              ),
            for (final s in roots) ...[
              _SessionCard(
                session: s,
                sessions: sessions,
                onRun: _run,
                api: _api,
              ),
              if (sessions.items.any((c) => c.parentId == s.id)) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: TextButton.icon(
                    onPressed: () => setState(() {
                      _openSubagents.contains(s.id)
                          ? _openSubagents.remove(s.id)
                          : _openSubagents.add(s.id);
                    }),
                    icon: Icon(
                      _openSubagents.contains(s.id)
                          ? Icons.expand_less
                          : Icons.expand_more,
                    ),
                    label: Text(
                      '${sessions.items.where((c) => c.parentId == s.id).length} subagents',
                    ),
                  ),
                ),
                if (_openSubagents.contains(s.id))
                  for (final c in sessions.items.where(
                    (c) => c.parentId == s.id,
                  ))
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: _SessionCard(
                        session: c,
                        sessions: sessions,
                        onRun: _run,
                        api: _api,
                      ),
                    ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.session,
    required this.sessions,
    required this.onRun,
    required this.api,
  });

  final GpSession session;
  final GpSessions sessions;
  final Future<void> Function(Future<void> Function()) onRun;
  final GoProxyClient api;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = session;
    final status = sessionStatus(s, DateTime.now().toUtc());
    final statusColor = switch (status) {
      'blocked' => scheme.error,
      'waiting' => Colors.amber.shade700,
      'working' => Colors.green.shade600,
      _ => scheme.outline,
    };
    final idle = status == 'idle';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                gpChip(status, statusColor),
                IconButton(
                  key: Key('goproxy-session-info-${s.id}'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.info_outline_rounded, size: 20),
                  onPressed: () => _info(context),
                ),
              ],
            ),
            Text(
              [
                if (s.model.isNotEmpty) s.model,
                '${s.requests} req',
                if (s.cacheHitPct != null) 'cache ${s.cacheHitPct!.round()}%',
                if (s.lastSeen != null) fmtAgo(s.lastSeen!),
                if (s.customHours)
                  'own hours: ${describeLocalWindows(utcToLocalWindows(s.pauseWindows, offset: _offset))}',
              ].join(' · '),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (!idle || s.paused || s.blocked)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Pause in peak hours'),
                  Switch(
                    key: Key('goproxy-session-pause-${s.id}'),
                    value: s.paused,
                    onChanged: sessions.coversModel(s)
                        ? (v) => onRun(() => api.setSessionPaused(s.id, v))
                        : null,
                  ),
                  if (s.paused && s.pauseActive)
                    TextButton(
                      key: Key('goproxy-session-resume-${s.id}'),
                      onPressed: () => onRun(() => api.resumeSession(s.id)),
                      child: const Text('Resume now'),
                    ),
                  if (s.blocked)
                    TextButton(
                      key: Key('goproxy-session-unblock-${s.id}'),
                      onPressed: () =>
                          onRun(() => api.unblockCacheSession(s.id)),
                      child: const Text('Unblock'),
                    ),
                  TextButton(
                    key: Key('goproxy-session-hours-${s.id}'),
                    onPressed: () => _editHours(context),
                    child: const Text('Pause hours…'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  void _info(BuildContext context) {
    final s = session;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Session'),
        content: SingleChildScrollView(
          child: SelectableText(
            [
              if (s.title.isNotEmpty) 'Title: ${s.title}',
              if (s.firstPrompt.isNotEmpty) 'First prompt: ${s.firstPrompt}',
              if (s.model.isNotEmpty) 'Model: ${s.model}',
              'ID: ${s.id}',
              if (s.firstSeen != null)
                'First seen: ${s.firstSeen!.toLocal().toString().substring(0, 16)}',
              'Tokens: in ${fmtCount(s.inputTokens)} · out ${fmtCount(s.outputTokens)}',
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _editHours(BuildContext context) async {
    final result = await showDialog<_HoursChoice>(
      context: context,
      builder: (_) => _PauseHoursDialog(session: session),
    );
    if (result == null) return;
    final own = result.own;
    await onRun(
      () => api.setSessionPauseWindows(
        session.id,
        own == null
            ? null
            : [
                for (final w in own)
                  ...localToUtcWindows(
                    days: w.days,
                    from: w.from,
                    to: w.to,
                    offset: _offset,
                  ),
              ],
      ),
    );
  }
}

/// The session's own hours; null = the peak hours of Settings.
typedef _HoursChoice = ({List<LocalWindow>? own});

class _PauseHoursDialog extends StatefulWidget {
  const _PauseHoursDialog({required this.session});

  final GpSession session;

  @override
  State<_PauseHoursDialog> createState() => _PauseHoursDialogState();
}

class _PauseHoursDialogState extends State<_PauseHoursDialog> {
  late bool _custom = widget.session.customHours;
  late final List<LocalWindow> _hours = _known();

  static const _new = LocalWindow(days: {}, from: '08:00', to: '18:00');

  List<LocalWindow> _known() {
    final own = utcToLocalWindows(widget.session.pauseWindows, offset: _offset);
    return own.isEmpty ? [_new] : own;
  }

  void _change(int i, {Set<int>? days, String? from, String? to}) {
    final w = _hours[i];
    setState(
      () => _hours[i] = LocalWindow(
        days: days ?? w.days,
        from: from ?? w.from,
        to: to ?? w.to,
      ),
    );
  }

  Future<void> _pick(int i, {required bool start}) async {
    final w = _hours[i];
    final parts = (start ? w.from : w.to).split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(parts[0]),
        minute: int.parse(parts[1]),
      ),
    );
    if (picked == null || !mounted) return;
    final v =
        '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}';
    start ? _change(i, from: v) : _change(i, to: v);
  }

  List<Widget> _window(int i, LocalWindow w) => [
    if (i > 0) const Divider(),
    Wrap(
      spacing: 4,
      children: [
        for (var d = 1; d <= 7; d++)
          FilterChip(
            label: Text(kWeekdayNames[d - 1]),
            selected: w.days.contains(d),
            onSelected: (on) => _change(
              i,
              days: on ? {...w.days, d} : ({...w.days}..remove(d)),
            ),
          ),
      ],
    ),
    Row(
      children: [
        Expanded(
          child: Wrap(
            children: [
              TextButton(
                onPressed: () => _pick(i, start: true),
                child: Text('From ${w.from}'),
              ),
              TextButton(
                onPressed: () => _pick(i, start: false),
                child: Text('To ${w.to}'),
              ),
            ],
          ),
        ),
        if (_hours.length > 1)
          IconButton(
            key: Key('goproxy-hours-remove-$i'),
            tooltip: 'Remove these hours',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => setState(() => _hours.removeAt(i)),
          ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Pause hours'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RadioGroup<bool>(
            groupValue: _custom,
            onChanged: (v) => setState(() => _custom = v ?? false),
            child: const Column(
              children: [
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  title: Text('Use the peak hours of Settings'),
                ),
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  value: true,
                  title: Text('Own hours (your local time)'),
                ),
              ],
            ),
          ),
          if (_custom) ...[
            for (final (i, w) in _hours.indexed) ..._window(i, w),
            TextButton.icon(
              key: const Key('goproxy-hours-add'),
              onPressed: () => setState(() => _hours.add(_new)),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add hours'),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('goproxy-hours-save'),
        onPressed: _custom && _hours.any((w) => w.days.isEmpty)
            ? null
            : () => Navigator.of(context).pop((own: _custom ? _hours : null)),
        child: const Text('Save'),
      ),
    ],
  );
}
