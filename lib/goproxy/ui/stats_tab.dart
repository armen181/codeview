import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/request_details.dart';
import 'package:codeview/goproxy/ui/stats_chart.dart';

String _pct(double? v) => v == null ? '—' : '${v.round()}%';

String _speed(double tps, int samples) =>
    samples <= 0 || tps <= 0 ? '—' : '${tps.round()} tok/s';

String _plural(int n, String word) =>
    '${fmtCount(n)} $word${n == 1 ? '' : 's'}';

String _ms(int ms) => ms <= 0 ? '—' : '$ms ms';

String _when(DateTime t) {
  final local = t.toLocal();
  final now = DateTime.now();
  if (now.difference(local).inHours < 24) return fmtAgo(t);
  return '${local.month}/${local.day} ${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

Widget _sectionTitle(BuildContext context, String text, {Widget? trailing}) =>
    Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );

/// Cached / new / output as one thin stacked bar.
Widget tokenMixBar(BuildContext context, List<(int, Color)> parts) {
  final total = parts.fold<int>(0, (a, p) => a + p.$1);
  if (total <= 0) return const SizedBox(height: 6);
  return ClipRRect(
    borderRadius: BorderRadius.circular(3),
    child: SizedBox(
      height: 6,
      child: Row(
        children: [
          for (final (v, c) in parts)
            if (v > 0)
              Expanded(
                flex: (v * 1000 / total).ceil(),
                child: ColoredBox(color: c),
              ),
        ],
      ),
    ),
  );
}

// ---- the tab -----------------------------------------------------------------

/// GoProxy → Stats: the web UI's Statistics page.
class StatsTab extends StatefulWidget {
  const StatsTab({
    super.key,
    required this.controller,
    this.refreshEvery = const Duration(seconds: 15),
  });

  final GoProxyController controller;
  final Duration refreshEvery;

  @override
  State<StatsTab> createState() => _StatsTabState();
}

enum _SessSort {
  lastSeen('last active'),
  name('name'),
  requests('requests'),
  tokens('tokens'),
  cache('cache'),
  speed('speed'),
  cost('cost');

  const _SessSort(this.label);
  final String label;
}

class _StatsTabState extends State<StatsTab> with GpWhileShown {
  int _hours = 24;
  String? _userId;
  String? _userName;
  GpStats? _stats;
  GpSeries? _series;
  GpProviderLimits? _limits;
  GpStats? _sessStats;
  int _sessMinutes = 30;
  _SessSort _sort = _SessSort.lastSeen;
  String? _error;

  /// The shown figures are for the choice before: new ones are on the way.
  bool _old = false;

  /// The sections below the chart and the sessions the user opened.
  Set<String> _opened = {};

  GoProxyClient get _api => widget.controller.api;

  @override
  void initState() {
    super.initState();
    widget.controller.store.loadGoProxyStatsOpen().then((keys) {
      if (mounted) setState(() => _opened = keys);
    });
  }

  @override
  List<GpRead> get reads => [(every: widget.refreshEvery, read: _load)];

  Future<void> _load() async {
    final hours = _hours, user = _userId, sess = _sessMinutes;
    // The answer to a choice that is no longer selected is dropped.
    bool stale() =>
        !mounted || hours != _hours || user != _userId || sess != _sessMinutes;
    try {
      final results = await Future.wait<Object?>([
        _api.stats(hours: hours, userId: user),
        _api.statsSeries(hours: hours, userId: user),
        _api
            .providerLimits(userId: user)
            .then<Object?>((v) => v, onError: (Object _) => null),
        sess == 0
            ? _api.stats(hours: 0, userId: user)
            : _api.stats(minutes: sess, userId: user),
      ]);
      if (stale()) return;
      setState(() {
        _stats = results[0] as GpStats;
        _series = results[1] as GpSeries;
        _limits = results[2] as GpProviderLimits?;
        _sessStats = results[3] as GpStats;
        _error = null;
        _old = false;
      });
    } on GoProxyException catch (e) {
      if (!stale()) setState(() => _error = e.message);
    }
  }

  void _select({
    int? hours,
    String? userId,
    String? userName,
    bool clearUser = false,
  }) {
    setState(() {
      if (hours != null) _hours = hours;
      if (clearUser) {
        _userId = null;
        _userName = null;
      } else if (userId != null) {
        _userId = userId;
        _userName = userName;
      }
      _old = _stats != null;
      _error = null;
    });
    _load();
  }

  void _openFailed({String? model}) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          FailedPage(api: _api, hours: _hours, userId: _userId, model: model),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    final theme = Theme.of(context);
    final users = [...?s?.userList];
    if (_userId != null && users.every((u) => u.id != _userId)) {
      users.add((id: _userId!, name: _userName ?? _userId!));
    }
    // Figures of the choice before stay, faded, until the new ones are there.
    Widget aged(Widget child) => AnimatedOpacity(
      opacity: _old ? 0.45 : 1,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      child: child,
    );
    final list = RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          Center(
            child: SegmentedButton<int>(
              key: const Key('goproxy-stats-window'),
              segments: const [
                ButtonSegment(value: 1, label: Text('1 h')),
                ButtonSegment(value: 24, label: Text('24 h')),
                ButtonSegment(value: 168, label: Text('7 d')),
                ButtonSegment(value: 0, label: Text('All')),
              ],
              selected: {_hours},
              showSelectedIcon: false,
              onSelectionChanged: (v) => _select(hours: v.first),
            ),
          ),
          if (users.length >= 2 || _userId != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DropdownButtonFormField<String>(
                key: const Key('goproxy-stats-user'),
                initialValue: _userId ?? '',
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'User',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('All users')),
                  for (final u in users)
                    DropdownMenuItem(value: u.id, child: Text(u.name)),
                ],
                onChanged: (v) => v == null || v.isEmpty
                    ? _select(clearUser: true)
                    : _select(
                        userId: v,
                        userName: users.firstWhere((u) => u.id == v).name,
                      ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Updates live'
              '${_hours == 0 && s?.oldestRecord != null ? ' · all kept history, since ${_when(s!.oldestRecord!)}' : ''}',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (s == null && _error == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (s != null)
            for (final part in [
              if (_series != null) ...[
                _sectionTitle(context, 'Activity'),
                ActivityChart(series: _series!),
              ],
              ..._sessionsCard(context),
              ..._fold(
                context,
                'totals',
                'Totals',
                '${_plural(s.requests, 'request')} · ${fmtCount(s.errors)} failed',
                () => [_kpis(context, s)],
              ),
              if (_limits case final limits? when limits.accounts.isNotEmpty)
                ..._fold(
                  context,
                  'providers',
                  'Provider limits',
                  _plural(limits.accounts.length, 'account'),
                  () => _providerLimits(context, limits),
                ),
              if (s.models.isNotEmpty)
                ..._fold(
                  context,
                  'models',
                  'Models',
                  _plural(s.models.length, 'model'),
                  () => _modelsCard(context, s),
                ),
              if (_userId == null && s.users.length >= 2)
                ..._fold(
                  context,
                  'users',
                  'Users',
                  _plural(s.users.length, 'user'),
                  () => _usersCard(context, s),
                ),
            ])
              aged(part),
        ],
      ),
    );
    return Column(
      children: [
        SizedBox(
          height: 3,
          child: _old && _error == null
              ? const LinearProgressIndicator()
              : null,
        ),
        Expanded(child: list),
      ],
    );
  }

  /// A section that shows only its title and [line] until it is opened.
  List<Widget> _fold(
    BuildContext context,
    String key,
    String title,
    String line,
    List<Widget> Function() body,
  ) {
    final open = _opened.contains(key);
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 8),
      ListTile(
        key: Key('goproxy-fold-$key'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        title: Row(
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        trailing: Icon(
          open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
        ),
        onTap: () {
          setState(() => open ? _opened.remove(key) : _opened.add(key));
          widget.controller.store.setGoProxyStatsOpen(_opened);
        },
      ),
      if (open) ...body(),
    ];
  }

  Widget _kpis(BuildContext context, GpStats s) {
    final scheme = Theme.of(context).colorScheme;
    Widget tile(
      String label,
      String value, {
      Widget? extra,
      VoidCallback? onTap,
      Key? key,
    }) => Card(
      key: key,
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(label, style: Theme.of(context).textTheme.labelSmall),
              ?extra,
            ],
          ),
        ),
      ),
    );
    final tiles = [
      tile('requests', fmtCount(s.requests)),
      tile(
        s.errorsClearedAt == null
            ? 'failed'
            : 'failed since ${s.errorsClearedAt!.toLocal().toString().substring(11, 16)}',
        fmtCount(s.errors),
        key: const Key('goproxy-kpi-failed'),
        onTap: () => _openFailed(),
      ),
      tile(
        'tokens',
        fmtCount(s.tokens),
        extra: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              tokenMixBar(context, [
                (s.cacheRead, scheme.primary.withValues(alpha: 0.35)),
                (s.freshInput, scheme.primary),
                (s.tokensOut, Colors.green.shade500),
              ]),
              const SizedBox(height: 2),
              Text(
                'New ${fmtCount(s.freshInput)} · Cached ${fmtCount(s.cacheRead)} · '
                'Out ${fmtCount(s.tokensOut)}',
                style: const TextStyle(fontSize: 10),
              ),
            ],
          ),
        ),
      ),
      tile('cache hit', _pct(s.cacheHitPercent)),
      tile('speed', _speed(s.speedTps, s.speedSamples)),
      tile('first token', _ms(s.firstTokenMs)),
      tile('est. cost', fmtUsd(s.costUsd)),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth > 560 ? 4 : 2;
        final width = (box.maxWidth - 8 * (columns - 1)) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final t in tiles) SizedBox(width: width, child: t)],
        );
      },
    );
  }

  List<Widget> _providerLimits(BuildContext context, GpProviderLimits limits) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now().toUtc();
    return [
      if (limits.userFiltered)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            'Provider figures are for the whole account.',
            style: theme.textTheme.labelSmall,
          ),
        ),
      for (final a in limits.accounts)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${a.name}${a.tier.isEmpty ? '' : ' · ${a.tier}'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  gpProviderLabel(a.provider),
                  style: theme.textTheme.labelSmall,
                ),
                for (final w in a.windows) ...[
                  const Divider(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          w.label,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => WindowRequestsPage(
                              api: _api,
                              accountId: a.id,
                              title: '${a.name} · ${w.label}',
                              from: w.sliding || w.start == null
                                  ? now.subtract(Duration(seconds: w.seconds))
                                  : w.start!,
                            ),
                          ),
                        ),
                        child: const Text('Requests'),
                      ),
                    ],
                  ),
                  Text(
                    w.sliding || w.start == null
                        ? 'last ${(w.seconds / 3600).round()} hours'
                              '${w.resetsAt == null ? '' : ' · provider resets ${fmtUntil(w.resetsAt!)}'}'
                        : 'since ${_when(w.start!)}'
                              '${w.resetsAt == null ? '' : ' · resets ${fmtUntil(w.resetsAt!)}'}',
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${w.requests} requests${w.errors > 0 ? ' · ${w.errors} failed' : ''}',
                  ),
                  const SizedBox(height: 4),
                  tokenMixBar(context, [
                    (w.cached, scheme.primary.withValues(alpha: 0.35)),
                    (w.cacheWrite, scheme.tertiary),
                    (w.freshInput, scheme.primary),
                    (w.output, Colors.green.shade500),
                  ]),
                  Text(
                    'Input ${fmtCount(w.inputTokens)} · Cache read ${fmtCount(w.cached)} · '
                    'Cache write ${fmtCount(w.cacheWrite)} · Output ${fmtCount(w.output)}',
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    a.provider == 'open-design'
                        // The field is left out when it is 0.
                        ? 'GoProxy ≈ ${fmtCount(w.goproxyCredits ?? 0)} credits'
                              '${w.creditGapPercent == null ? '' : ' (${w.creditGapPercent! >= 0 ? '+' : ''}${w.creditGapPercent!.toStringAsFixed(1)}% vs provider)'}'
                              '${w.listUsd > 0 ? ' · list ${fmtUsd(w.listUsd)}' : ''}'
                        : 'GoProxy ≈ ${fmtUsd(w.chargedUsd)}'
                              '${w.unit == 'usd' && w.limit != null && w.limit! > 0 ? ' · ${(w.chargedUsd * 100 / w.limit!).round()}% of ${fmtUsd(w.limit!)}' : ''}'
                              '${(w.listUsd - w.chargedUsd).abs() > 0.005 ? ' · list ${fmtUsd(w.listUsd)}' : ''}'
                              '${w.unpriced > 0 ? ' · +${w.unpriced} without a price' : ''}',
                    style: TextStyle(
                      color: (w.creditGapPercent ?? 0).abs() > 5
                          ? scheme.error
                          : null,
                    ),
                  ),
                  if (w.percent != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Provider: ${w.unit == 'credits' ? '${fmtCount(w.used ?? 0)} of ${fmtCount(w.limit ?? 0)} credits' : '${fmtUsd(w.used ?? 0)} of ${fmtUsd(w.limit ?? 0)}'} '
                      '(${w.percent!.round()}%)'
                      '${w.readAt == null ? '' : ' · read ${fmtAgo(w.readAt!)}'}',
                      style: theme.textTheme.labelSmall,
                    ),
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (w.percent! / 100).clamp(0, 1).toDouble(),
                        minHeight: 6,
                        color: quotaColor(w.percent!, scheme),
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      if (limits.accounts.any((a) => a.provider == 'open-design'))
        Text(
          'Open-Design: 1 credit = \$0.0001. Plan credits = list price × the '
          'model’s plan share, rounded up per request as Open-Design does.',
          style: theme.textTheme.labelSmall,
        ),
    ];
  }

  List<GpSessionStats> _sortedSessions() {
    final all = [...?_sessStats?.sessions];
    all.sort(
      (a, b) => _sort == _SessSort.lastSeen
          ? (b.lastSeen ?? DateTime(0)).compareTo(a.lastSeen ?? DateTime(0))
          : b.tokens.compareTo(a.tokens),
    );
    final top = all.take(50).toList();
    int cmp(GpSessionStats a, GpSessionStats b) => switch (_sort) {
      _SessSort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      _SessSort.lastSeen => (b.lastSeen ?? DateTime(0)).compareTo(
        a.lastSeen ?? DateTime(0),
      ),
      _SessSort.requests => b.requests.compareTo(a.requests),
      _SessSort.tokens => b.tokens.compareTo(a.tokens),
      _SessSort.cache => (b.cacheHitPercent ?? -1).compareTo(
        a.cacheHitPercent ?? -1,
      ),
      _SessSort.speed => (b.speedSamples > 0 ? b.tps : -1).compareTo(
        a.speedSamples > 0 ? a.tps : -1,
      ),
      _SessSort.cost => b.costUsd.compareTo(a.costUsd),
    };
    top.sort(cmp);
    return top;
  }

  List<Widget> _sessionsCard(BuildContext context) {
    final theme = Theme.of(context);
    final sessions = _sortedSessions();
    const periods = [30, 60, 120, 360, 1440, 10080, 0];
    String periodLabel(int m) => switch (m) {
      0 => 'All time',
      < 60 => 'Last $m min',
      <= 1440 => 'Last ${m ~/ 60} h',
      _ => 'Last ${m ~/ 1440} days',
    };
    return [
      _sectionTitle(context, 'Sessions'),
      Row(
        children: [
          Expanded(
            child: DropdownButton<int>(
              key: const Key('goproxy-sessions-period'),
              isExpanded: true,
              value: _sessMinutes,
              items: [
                for (final p in periods)
                  DropdownMenuItem(value: p, child: Text(periodLabel(p))),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _sessMinutes = v;
                  _old = true;
                  _error = null;
                });
                _load();
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButton<_SessSort>(
              key: const Key('goproxy-sessions-sort'),
              isExpanded: true,
              value: _sort,
              items: [
                for (final s in _SessSort.values)
                  DropdownMenuItem(value: s, child: Text('By ${s.label}')),
              ],
              onChanged: (v) => setState(() => _sort = v ?? _sort),
            ),
          ),
        ],
      ),
      if (sessions.isEmpty)
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('No sessions in this period.'),
        ),
      for (final s in sessions)
        ListTile(
          key: Key('goproxy-stats-session-${s.id}'),
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            s.id.isEmpty
                ? 'requests without an opencode session'
                : [
                    if (s.model.isNotEmpty) s.model,
                    if (s.subagents > 0) '${s.subagents} subagents',
                    if (s.errors > 0) '${s.errors} failed',
                    if (s.lastSeen != null) _when(s.lastSeen!),
                  ].join(' · '),
          ),
          trailing: Text(
            '${s.requests} req · ${fmtCount(s.tokens)}\n'
            '${_pct(s.cacheHitPercent)} · ${fmtUsd(s.costUsd)}',
            textAlign: TextAlign.end,
            style: theme.textTheme.labelSmall,
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SessionStatsPage(
                api: _api,
                session: s,
                hours: _hours,
                userId: _userId,
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _modelsCard(BuildContext context, GpStats s) {
    final theme = Theme.of(context);
    return [
      for (final m in s.models)
        ListTile(
          key: m.errors > 0 ? Key('goproxy-model-failed-${m.model}') : null,
          // The failed ones, from anywhere on the row.
          onTap: m.errors > 0 ? () => _openFailed(model: m.model) : null,
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(m.model),
          subtitle: Text(
            [
              if (m.provider.isNotEmpty) gpProviderLabel(m.provider),
              '${m.requests} req',
              'cache ${_pct(m.cacheHitPercent)}',
              _speed(m.tps, m.speedSamples),
              'first ${_ms(m.firstTokenMs)}',
            ].join(' · '),
          ),
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(fmtCount(m.tokens), style: theme.textTheme.labelMedium),
              if (m.costUsd > 0)
                Text(fmtUsd(m.costUsd), style: theme.textTheme.labelSmall),
              if (m.errors > 0)
                Text(
                  '${m.errors} failed',
                  style: TextStyle(
                    fontSize: 11,
                    color: gpTextColor(context, theme.colorScheme.error),
                    decoration: TextDecoration.underline,
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _usersCard(BuildContext context, GpStats s) {
    final theme = Theme.of(context);
    return [
      for (final u in s.users)
        ListTile(
          key: Key('goproxy-stats-user-${u.id}'),
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(u.name),
          subtitle: Text(
            [
              '${u.requests} req',
              'cache ${_pct(u.cacheHitPercent)}',
              _speed(u.tps, u.speedSamples),
              if (u.monthlyBudget > 0) 'budget ${fmtUsd(u.monthlyBudget)}/mo',
            ].join(' · '),
          ),
          trailing: Text(
            '${fmtCount(u.tokens)}\n${fmtUsd(u.costUsd)}',
            textAlign: TextAlign.end,
            style: theme.textTheme.labelSmall,
          ),
          onTap: () => _select(userId: u.id, userName: u.name),
        ),
    ];
  }
}

// ---- Failed requests ----------------------------------------------------------

/// The web UI's Failed dialog: list + top errors, Clear / Undo, cleared rows.
class FailedPage extends StatefulWidget {
  const FailedPage({
    super.key,
    required this.api,
    required this.hours,
    this.userId,
    this.model,
  });

  final GoProxyClient api;
  final int hours;
  final String? userId;
  final String? model;

  @override
  State<FailedPage> createState() => _FailedPageState();
}

class _FailedPageState extends State<FailedPage> with GpPageLoad<FailedPage> {
  GpFailed? _failed;
  bool _showCleared = false;

  /// The mark before the last clear (for Undo); null = nothing to undo.
  String? _undoMark;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => loadPage(
    () => widget.api.failed(
      hours: widget.hours,
      userId: widget.userId,
      model: widget.model,
      cleared: _showCleared,
    ),
    (failed) => _failed = failed,
    empty: _failed == null,
  );

  Future<void> _clear() async {
    final mark = await gpCall(context, widget.api.clearErrors);
    if (mark == null || !mounted) return;
    setState(() => _undoMark = mark.previous);
    gpSnack(context, 'Errors cleared — they stop counting');
    await _load();
  }

  Future<void> _undo() async {
    final mark = _undoMark;
    if (mark == null) return;
    await gpCall(context, () => widget.api.undoClearErrors(mark));
    if (!mounted) return;
    setState(() => _undoMark = null);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final f = _failed;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.model == null ? 'Failed requests' : 'Failed · ${widget.model}',
        ),
      ),
      body: f == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Text(
                    '${f.total} failed'
                    '${f.errorsClearedAt == null ? '' : ' since ${f.errorsClearedAt!.toLocal().toString().substring(11, 16)}'}'
                    ' · newest ${f.items.length} listed',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton.tonal(
                        key: const Key('goproxy-clear-errors'),
                        onPressed: _clear,
                        child: const Text('Clear errors'),
                      ),
                      if (_undoMark != null)
                        TextButton(
                          key: const Key('goproxy-undo-clear'),
                          onPressed: _undo,
                          child: const Text('Undo clear'),
                        ),
                      if (f.clearedCount > 0 || _showCleared)
                        TextButton(
                          key: const Key('goproxy-show-cleared'),
                          onPressed: () {
                            setState(() => _showCleared = !_showCleared);
                            _load();
                          },
                          child: Text(
                            _showCleared
                                ? 'Hide cleared'
                                : 'Show cleared (${f.clearedCount})',
                          ),
                        ),
                    ],
                  ),
                  if (f.groups.isNotEmpty) _sectionTitle(context, 'Top errors'),
                  for (final g in f.groups)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 15,
                        backgroundColor: scheme.errorContainer,
                        child: Text(
                          '${g.count}',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onErrorContainer,
                          ),
                        ),
                      ),
                      title: Text(
                        g.error.isEmpty ? 'HTTP ${g.status}' : g.error,
                      ),
                      subtitle: Text(
                        g.status == 0 ? 'no answer' : 'HTTP ${g.status}',
                      ),
                    ),
                  if (f.items.isNotEmpty) _sectionTitle(context, 'Requests'),
                  for (final i in f.items)
                    Opacity(
                      opacity: i.cleared ? 0.45 : 1,
                      child: ListTile(
                        onTap: () => gpShowFailed(context, i),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${i.model} · ${i.account}'),
                        subtitle: Text(
                          '${i.status == 0 ? 'no answer' : i.status} · ${i.error}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: i.time == null
                            ? null
                            : Text(
                                _when(i.time!),
                                style: theme.textTheme.labelSmall,
                              ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

// ---- provider window requests ---------------------------------------------------

class WindowRequestsPage extends StatefulWidget {
  const WindowRequestsPage({
    super.key,
    required this.api,
    required this.accountId,
    required this.title,
    required this.from,
  });

  final GoProxyClient api;
  final String accountId;
  final String title;
  final DateTime from;

  @override
  State<WindowRequestsPage> createState() => _WindowRequestsPageState();
}

class _WindowRequestsPageState extends State<WindowRequestsPage>
    with GpPageLoad<WindowRequestsPage> {
  List<GpWindowRequest>? _rows;
  late final DateTime _to = DateTime.now().toUtc();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => loadPage(
    () =>
        widget.api.windowRequests(widget.accountId, from: widget.from, to: _to),
    (rows) => _rows = rows,
    empty: _rows == null,
  );

  Future<void> _copyCsv() async {
    final csv = await gpCall(
      context,
      () => widget.api.windowRequestsCsv(
        widget.accountId,
        from: widget.from,
        to: _to,
      ),
    );
    if (csv == null || !mounted) return;
    await gpCopy(
      context,
      csv,
      done: 'CSV copied (${csv.split('\n').length - 1} rows)',
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final theme = Theme.of(context);
    double sum(double Function(GpWindowRequest) f) =>
        (rows ?? const []).fold(0, (a, r) => a + f(r));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Copy CSV',
            icon: const Icon(Icons.table_view_rounded),
            onPressed: _copyCsv,
          ),
        ],
      ),
      body: rows == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Text(
                  '${rows.length} requests · '
                  '${sum((r) => r.credits) > 0 ? '${fmtCount(sum((r) => r.credits))} credits' : 'charged ${fmtUsd(sum((r) => r.charged))}'}'
                  ' · list ${fmtUsd(sum((r) => r.listUsd))}\n'
                  'New ${fmtCount(sum((r) => r.freshInput.toDouble()))} · Cached '
                  '${fmtCount(sum((r) => r.cached.toDouble()))} · Out '
                  '${fmtCount(sum((r) => r.output.toDouble()))}',
                ),
                const Divider(),
                for (final r in rows.take(500))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${r.model} · ${r.status}'),
                    subtitle: Text(
                      'in ${fmtCount(r.input)} (cached ${fmtCount(r.cached)}) · '
                      'out ${fmtCount(r.output)} · ${(r.latencyMs / 1000).toStringAsFixed(1)} s'
                      '${r.error.isEmpty ? '' : ' · ${r.error}'}',
                    ),
                    trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          r.credits > 0
                              ? '${fmtCount(r.credits)} credits'
                              : r.priced
                              ? fmtUsd(r.charged)
                              : 'no price',
                        ),
                        if (r.time != null)
                          Text(
                            _when(r.time!),
                            style: theme.textTheme.labelSmall,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

// ---- one session ------------------------------------------------------------------

class SessionStatsPage extends StatefulWidget {
  const SessionStatsPage({
    super.key,
    required this.api,
    required this.session,
    required this.hours,
    this.userId,
  });

  final GoProxyClient api;
  final GpSessionStats session;
  final int hours;
  final String? userId;

  @override
  State<SessionStatsPage> createState() => _SessionStatsPageState();
}

class _SessionStatsPageState extends State<SessionStatsPage>
    with GpPageLoad<SessionStatsPage> {
  GpSeries? _series;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() {
    final s = widget.session;
    return loadPage(
      () => widget.api.statsSeries(
        hours: widget.hours,
        userId: widget.userId,
        sessionId: s.id.isEmpty ? '-' : s.id,
        from: s.id.isEmpty ? null : s.firstSeen,
        to: s.id.isEmpty ? null : s.lastSeen?.add(const Duration(seconds: 60)),
      ),
      (series) => _series = series,
      empty: _series == null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final theme = Theme.of(context);
    Widget cell(String label, String value) => SizedBox(
      width: 110,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: theme.textTheme.titleMedium),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 10,
            children: [
              cell('requests', '${s.requests}'),
              cell('tokens', fmtCount(s.tokens)),
              cell('cache hit', _pct(s.cacheHitPercent)),
              cell('speed', _speed(s.tps, s.speedSamples)),
              cell('first token', _ms(s.firstTokenMs)),
              cell('est. cost', fmtUsd(s.costUsd)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            [
              if (s.model.isNotEmpty) s.model,
              if (s.subagents > 0) '${s.subagents} subagents',
              if (s.firstSeen != null && s.lastSeen != null)
                '${_when(s.firstSeen!)} – ${_when(s.lastSeen!)}',
            ].join(' · '),
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 12),
          if (_series == null)
            GpWaiting(problem: loadProblem, onRetry: _load)
          else
            ActivityChart(series: _series!),
        ],
      ),
    );
  }
}
