import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/request_details.dart';
import 'package:codeview/goproxy/ui/requests_page.dart';
import 'package:codeview/goproxy/ui/stats_tab.dart';

String _hm(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// GoProxy → Overview: the web UI's Dashboard.
class OverviewTab extends StatefulWidget {
  const OverviewTab({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<OverviewTab> with GpWhileShown {
  GpStats? _today;
  DateTime? _todayAt;
  List<GpActive> _open = const [];

  /// An older GoProxy does not say what is open.
  bool _noOpenList = false;

  GoProxyController get _gp => widget.controller;

  @override
  List<GpRead> get reads => [
    // As often as the web UI.
    (every: const Duration(seconds: 15), read: _loadToday),
    (every: const Duration(seconds: 2), read: _loadOpen),
  ];

  bool _loadingOpen = false;

  /// What GoProxy does right now.
  Future<void> _loadOpen() async {
    if (_loadingOpen || _noOpenList) return;
    _loadingOpen = true;
    try {
      final open = await _gp.api.activeRequests();
      if (mounted) setState(() => _open = open);
    } on GoProxyException catch (e) {
      if (e.status == 404) _noOpenList = true;
      if (mounted && _open.isNotEmpty) setState(() => _open = const []);
    } finally {
      _loadingOpen = false;
    }
  }

  Future<void> _openAction(Future<void> Function() call) async {
    await gpCall(context, () async {
      try {
        await call();
      } on GoProxyException catch (e) {
        if (e.status != 404) rethrow;
        // It ended by itself meanwhile.
      }
    });
    await _loadOpen();
  }

  Future<void> _stop(GpActive a) async {
    if (!await gpConfirm(
      context,
      title: 'Stop this request?',
      body:
          '${a.model.split('/').last}: ${a.doing}. The program that sent it '
          'gets an error.',
      ok: 'Stop',
      danger: true,
    )) {
      return;
    }
    await _openAction(() => _gp.api.cancelActive(a.id));
  }

  List<Widget> _nowList(BuildContext context, GpState state) => [
    if (_open.isNotEmpty) GpSection('Now · ${_open.length} open'),
    for (final a in _open)
      Card(
        key: ValueKey('goproxy-now-${a.id}'),
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.model.split('/').last,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      [
                        if (a.accountId.isNotEmpty)
                          'on ${state.accountName(a.accountId)}',
                        a.doing,
                        if (a.sessionId.isEmpty && a.userName.isNotEmpty)
                          a.userName,
                      ].join(' · '),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              if (a.canResume)
                TextButton(
                  key: Key('goproxy-now-resume-${a.id}'),
                  onPressed: () =>
                      _openAction(() => _gp.api.resumeActive(a.id)),
                  child: const Text('Resume now'),
                ),
              if (a.canCancel)
                IconButton(
                  key: Key('goproxy-now-cancel-${a.id}'),
                  tooltip: 'Stop this request',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => _stop(a),
                ),
            ],
          ),
        ),
      ),
  ];

  Future<void> _loadToday() async {
    try {
      final stats = await _gp.api.stats(hours: 24);
      if (mounted) {
        setState(() {
          _today = stats;
          _todayAt = DateTime.now();
        });
      }
    } catch (_) {
      // The overview still works without the strip.
    }
  }

  Future<void> _refreshAll() async {
    await Future.wait([_gp.refresh(), _loadToday()]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _gp,
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      final state = _gp.state;
      return RefreshIndicator(
        onRefresh: _refreshAll,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            if (_gp.error != null)
              GpBanner(
                _gp.error!,
                color: scheme.error,
                icon: Icons.cloud_off_rounded,
              ),
            if (state == null && _gp.error == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (state != null) ..._dashboard(context, state),
          ],
        ),
      );
    },
  );

  List<Widget> _dashboard(BuildContext context, GpState state) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final h = state.health;
    final levelText = switch (h.level) {
      GpHealthLevel.green => 'Healthy',
      GpHealthLevel.amber => 'Some errors',
      GpHealthLevel.red => 'Failing',
      GpHealthLevel.none => 'Idle',
    };
    final ungrouped = [
      for (final a in state.accounts)
        if (state.groupOf(a.id) == null) a,
    ];
    return [
      if (state.paused)
        GpBanner(
          'Routing paused — requests fail fast until you resume it.',
          color: Colors.amber.shade700,
          icon: Icons.pause_circle_rounded,
        ),
      if (state.allLimited)
        GpBanner(
          'All accounts are out of quota — requests wait for the next reset.',
          color: scheme.error,
          icon: Icons.hourglass_bottom_rounded,
        ),
      for (final w in state.warnings)
        GpBanner(w, color: Colors.amber.shade700, icon: Icons.warning_amber),
      for (final b in state.cacheBlocked)
        GpBanner(
          'Cache guard stopped ${b.shortId}: ${b.model} · '
          '${b.misses}/${b.evaluated} misses · ~${fmtCount(b.wastedTokens)} '
          'tokens re-sent · ${b.cause}'
          '${b.blockedAt == null ? '' : ' · at ${_hm(b.blockedAt!)}'}',
          color: scheme.error,
          icon: Icons.block_rounded,
          action: TextButton(
            key: Key('goproxy-unblock-${b.id}'),
            onPressed: () async {
              await gpCall(context, () => _gp.api.unblockCacheSession(b.id));
              await _gp.refresh();
            },
            child: const Text('Unblock'),
          ),
        ),
      // Health of the last 5 minutes.
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: gpLevelColor(h.level, scheme),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    levelText,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'all providers · last 5 min',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              gpGrid([
                GpMetric('requests', '${h.requests}'),
                GpMetric('failed', '${h.failed}'),
                GpMetric(
                  'speed',
                  h.speedTps == 0 ? '—' : '${h.speedTps} tok/s',
                ),
                GpMetric(
                  'first token',
                  h.firstTokenMs == 0 ? '—' : '${h.firstTokenMs} ms',
                ),
              ]),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      _routingCard(context, state),
      // Below the switches: these come and go all the time.
      GpSmoothSize(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _nowList(context, state),
        ),
      ),
      if (_today != null) ..._todayStrip(context, _today!),
      if (state.sessionsActive > 0 || state.peakActive)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            [
              '${state.sessionsActive} sessions in the last 25 h',
              if (state.sessionsWaiting > 0)
                '${state.sessionsWaiting} waiting for off-peak',
              if (state.sessionsBlocked > 0) '${state.sessionsBlocked} stopped',
              if (state.peakActive && state.peakWindowEnd != null)
                'Peak hours until ${_hm(state.peakWindowEnd!)}'
              else if (state.peakNextStart != null)
                'Off-peak · next peak ${fmtUntil(state.peakNextStart!)}',
            ].join(' · '),
            style: theme.textTheme.bodySmall,
          ),
        ),
      if (state.groups.isNotEmpty) ...[
        const GpSection('Provider groups'),
        for (final g in state.groups) _GroupCard(group: g, state: state),
      ],
      GpSection('Accounts (${state.enabledAccounts} on)'),
      for (final a in ungrouped)
        _AccountCard(
          account: a,
          state: state,
          onClearCooldown: () async {
            await gpCall(context, () => _gp.api.clearCooldown(a.id));
            await _gp.refresh();
          },
        ),
      GpSection(
        'Live',
        trailing: TextButton(
          key: const Key('goproxy-request-log'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => RequestLogPage(controller: _gp),
            ),
          ),
          child: const Text('Request log'),
        ),
      ),
      if (state.requests.isEmpty)
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('No requests yet.'),
        ),
      for (final r in state.requests.take(6))
        GpRequestRow(
          request: r,
          accountName: state.accountName(r.accountId),
          onTap: () =>
              gpShowRequest(context, api: _gp.api, r: r, state: _gp.state),
        ),
      if (state.version.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Center(
            child: Text(
              'goproxyd ${state.version} · proxy :${state.proxyPort}',
              style: theme.textTheme.labelSmall,
            ),
          ),
        ),
    ];
  }

  List<Widget> _todayStrip(BuildContext context, GpStats s) => [
    GpSection(
      'Last 24 hours',
      trailing: _todayAt == null
          ? null
          : Text(
              'updated ${fmtAgo(_todayAt!.toUtc())}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
    ),
    gpGrid([
      GpMetric('requests', fmtCount(s.requests)),
      GpMetric('tokens', fmtCount(s.tokens)),
      GpMetric(
        s.errorsClearedAt == null
            ? 'failed'
            : 'failed since ${_hm(s.errorsClearedAt!)}',
        fmtCount(s.errors),
        key: const Key('goproxy-today-failed'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FailedPage(api: _gp.api, hours: 24),
          ),
        ),
      ),
      GpMetric('speed', s.speedMeasured ? '${s.speedTps.round()} tok/s' : '—'),
      GpMetric('est. cost', fmtUsd(s.costUsd)),
    ], wideColumns: 5),
  ];

  Widget _routingCard(BuildContext context, GpState state) {
    final preferredValid =
        state.preferred.isEmpty ||
        state.accounts.any((a) => a.id == state.preferred);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          SwitchListTile(
            key: const Key('goproxy-routing-switch'),
            title: const Text('Routing'),
            subtitle: Text(
              state.paused
                  ? 'Paused — turn on to serve requests again'
                  : state.activeAccount == null
                  ? 'On'
                  : 'On — next: ${state.activeAccount!.name}',
            ),
            value: !state.paused,
            onChanged: (on) async {
              await gpCall(context, () => _gp.api.setRoutingPaused(!on));
              await _gp.refresh();
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GpChoice<String>(
              key: const Key('goproxy-preferred'),
              label: 'Use first',
              value: preferredValid ? state.preferred : '',
              options: {
                '': 'My order',
                for (final a in state.accounts)
                  a.id: '${a.name} [${a.providerLabel}]',
              },
              onPicked: (v) async {
                await gpCall(
                  context,
                  () => _gp.api.setRouting(
                    rules: [
                      for (final r in (_gp.state ?? state).rules) r.toJson(),
                    ],
                    preferred: v,
                  ),
                );
                await _gp.refresh();
              },
            ),
          ),
          ListTile(
            leading: const Icon(Icons.sync_rounded),
            title: const Text('Re-check quotas now'),
            onTap: () async {
              final done = await gpCallDone(context, _gp.api.recheckQuotas);
              await _gp.refresh();
              if (done && context.mounted) {
                gpSnack(context, 'Quotas re-checked');
              }
            },
          ),
        ],
      ),
    );
  }
}

/// "$3.00 of $12.00 · resets in 2h · full ~14:30"; for Open-Design also
/// what GoProxy itself sent in the window.
String _windowText(GpQuotaWindow w) => [
  if (w.amount.isNotEmpty) w.amount,
  if (w.known && w.resetsAt != null) 'resets ${fmtUntil(w.resetsAt!)}',
  if (w.fullAt != null) 'full ~${_hm(w.fullAt!)}',
  if (w.goproxyListUsd > 0)
    'GoProxy sent ${fmtCount(w.goproxyCredits)} credits, list price '
        '${fmtUsd(w.goproxyListUsd)}',
].join(' · ');

/// A provider group: highest member percent per window, earliest reset.
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.state});

  final GpGroup group;
  final GpState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final members = [
      for (final id in group.accounts)
        ...state.accounts.where((a) => a.id == id),
    ];
    final windows = <String, ({double percent, DateTime? resets})>{};
    for (final a in members) {
      for (final w in a.windows.where((w) => w.known)) {
        final cur = windows[w.label];
        final resets = cur?.resets == null
            ? w.resetsAt
            : (w.resetsAt != null && w.resetsAt!.isBefore(cur!.resets!)
                  ? w.resetsAt
                  : cur!.resets);
        windows[w.label] = (
          percent: cur == null || w.percent > cur.percent
              ? w.percent
              : cur.percent,
          resets: resets,
        );
      }
    }
    final off =
        !group.enabled || group.paused || members.every((a) => !a.enabled);
    final limited = members.any((a) => a.limited);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        title: Row(
          children: [
            Expanded(
              child: Text(
                group.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (!group.enabled) gpChip('disabled', scheme.outline),
            if (group.paused) gpChip('paused', Colors.amber.shade700),
            const SizedBox(width: 4),
            gpChip(
              '${members.length} accts',
              off
                  ? scheme.outline
                  : limited
                  ? scheme.error
                  : scheme.primary,
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in windows.entries)
              GpQuotaBar(
                label: e.key,
                percent: e.value.percent,
                trailing: e.value.resets == null
                    ? ''
                    : ' · ${fmtUntil(e.value.resets!)}',
              ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        children: [
          for (final a in members)
            _AccountCard(account: a, state: state, compact: true),
        ],
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.account,
    required this.state,
    this.onClearCooldown,
    this.compact = false,
  });

  final GpAccount account;
  final GpState state;
  final VoidCallback? onClearCooldown;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final a = account;
    final (statusText, statusColor) = gpAccountStatus(a, scheme);
    final vpn = state.vpn[a.id];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: compact ? 0 : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    a.name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (state.preferred == a.id) ...[
                  gpChip('used first', scheme.primary),
                  const SizedBox(width: 4),
                ],
                gpChip(statusText, statusColor),
              ],
            ),
            Wrap(
              spacing: 6,
              children: [
                Text(a.providerLabel, style: theme.textTheme.labelSmall),
                if (a.keyMasked.isNotEmpty)
                  Text(a.keyMasked, style: theme.textTheme.labelSmall),
                if ((state.globalVpn || a.vpnEnabled) && vpn != null)
                  Text(vpn.label, style: theme.textTheme.labelSmall),
              ],
            ),
            if (a.health.requests > 0)
              Text(
                '5 min: ${a.health.requests} req · ${a.health.failed} failed'
                '${a.health.speedTps > 0 ? ' · ${a.health.speedTps} tok/s' : ''}',
                style: theme.textTheme.labelSmall,
              ),
            for (final w in a.windows)
              GpQuotaBar(
                label: w.label,
                percent: w.percent,
                limited: w.limited,
                known: w.known,
                detail: _windowText(w),
              ),
            if (a.tracked5h != null && a.control.isEmpty)
              Text(
                'Tracked: 5 h ${a.tracked5h!.requests} req · '
                '${fmtCount(a.tracked5h!.tokens)} tokens'
                '${a.tracked7d == null ? '' : ' · 7 d ${a.tracked7d!.requests} req'}',
                style: theme.textTheme.labelSmall,
              ),
            if (a.benched)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Benched ${fmtUntil(a.cooldownUntil!)}'
                      '${a.cooldownReason.isEmpty ? '' : ' · ${a.cooldownReason}'}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                  if (onClearCooldown != null)
                    TextButton(
                      key: Key('goproxy-clear-cooldown-${a.id}'),
                      onPressed: onClearCooldown,
                      child: const Text('Clear'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
