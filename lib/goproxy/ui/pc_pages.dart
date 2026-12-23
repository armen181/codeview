import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/terminal_page.dart';

// ---- shared ------------------------------------------------------------------

Color _okColor() => Colors.green.shade600;

/// "Not confirmed" / "Not checked yet" / "Online" / "Offline".
Widget machineStatusBadge(GpMachine m, ColorScheme scheme) {
  if (!m.confirmed || m.hostKeyChanged) {
    return gpChip('Not confirmed', Colors.amber.shade700);
  }
  if (m.checked == null) return gpChip('Not checked yet', scheme.outline);
  return m.online
      ? gpChip('Online', _okColor())
      : gpChip('Offline', scheme.error);
}

String _opencodeLine(GpMachine m) {
  if (m.opencodeVersion.isEmpty) return 'opencode not installed';
  if (m.opencodeTooOld) return 'opencode ${m.opencodeVersion} (too old)';
  if (m.opencodeUntested) {
    return 'opencode ${m.opencodeVersion} (untested version)';
  }
  return 'opencode ${m.opencodeVersion}';
}

/// Why the PC's web UI cannot be opened ('' = it can).
String webUiBlocker(GpMachine m) {
  if (!m.confirmed || m.hostKeyChanged) return 'Confirm the PC first';
  if (m.checked == null) return 'Not checked yet';
  if (!m.online) return 'The PC is offline';
  if (m.webUiHost != '0.0.0.0') return 'Turn the web UI on for the network';
  if (!m.webUiOn) return 'The web UI does not answer';
  return '';
}

const _programs = {'opencode': 'opencode', 'dsh': 'DSH'};

/// The actions of a PC: their names, and which programs each one restarts.
const _jobs = <String, (String, Set<String>)>{
  'install': ('Install opencode', {}),
  'update': ('Update opencode', {'opencode'}),
  'connect': ('Connect to GoProxy', {}),
  'disconnect': ('Disconnect from GoProxy', {'opencode'}),
  'webui': ('Web UI', {'opencode'}),
  'setup': ('Setup OpenCode', {'opencode'}),
  'models': ('Save models', {'opencode'}),
  'headertimeout': ('Save wait for the first answer', {'opencode'}),
  'dsh-setup': ('Set up DSH', {'dsh'}),
  'dsh-update': ('Update DSH', {'dsh'}),
  'dsh-restart': ('Restart web UI', {'dsh'}),
  'dsh-rollback': ('Change the DSH version', {'dsh'}),
  'dsh-disconnect': ('Disconnect DSH', {'dsh'}),
  'dsh-linger': ('Keep DSH running after a logout', {}),
  'dsh-refresh': ('Bring DSH up to date with GoProxy', {}),
  'update-all': ('Update everything', {'opencode', 'dsh'}),
};

String _workText(GpWork w) => w.open == 0
    ? 'last request ${w.ended == null ? 'just now' : fmtAgo(w.ended!)}'
    : '${w.open} open request${w.open == 1 ? '' : 's'}'
          '${w.since == null ? '' : ', the oldest started ${fmtAgo(w.since!)}'}';

enum _Busy { now, whenIdle }

/// Asks before an action stops a running answer. Null = cancelled.
Future<_Busy?> _askBusy(
  BuildContext context, {
  required String title,
  required List<Widget> body,
  required bool canWait,
}) => showDialog<_Busy>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...body,
          const SizedBox(height: 12),
          Text(
            'A running answer stops.'
            '${canWait ? ' "When idle" starts it by itself after 5 minutes '
                      'without a request.' : ''}',
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        key: const Key('goproxy-busy-cancel'),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('goproxy-busy-now'),
        onPressed: () => Navigator.of(context).pop(_Busy.now),
        child: const Text('Do it now'),
      ),
      if (canWait)
        FilledButton(
          key: const Key('goproxy-busy-idle'),
          onPressed: () => Navigator.of(context).pop(_Busy.whenIdle),
          child: const Text('When idle'),
        ),
    ],
  ),
);

/// What "Update everything" does on [m].
({List<String> lines, bool news}) _updatePlan(GpMachine m) {
  if (!m.online) return (lines: ['Offline: left out'], news: false);
  final lines = <String>[];
  var news = false;
  for (final (name, has, next) in [
    ('opencode', m.opencodeVersion, m.opencodeUpdate),
    ('DSH', m.dshVersion, m.dshUpdate),
  ]) {
    if (has.isEmpty) continue;
    if (name == 'DSH' && next.isNotEmpty && next == m.dshSkipVersion) {
      lines.add('DSH stays at $has: you went back from $next');
    } else if (next.isEmpty) {
      lines.add('$name $has: nothing newer known');
    } else {
      lines.add('$name $has → $next');
      news = true;
    }
  }
  if (lines.isEmpty) lines.add('Neither opencode nor DSH is installed');
  return (lines: lines, news: news);
}

/// Makes the terminal of [machine] a server of codeview's list and shows it,
/// with the kept shell [terminal] ('' = none).
typedef TerminalAsServer = void Function(GpMachine machine, String terminal);

/// Opens a terminal on [m]: the kept one with the id [terminal], or a new one
/// ('').
Future<void> openTerminal(
  BuildContext context,
  GoProxyController gp,
  GpMachine m,
  String terminal, {
  TerminalAsServer? asServer,
}) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TerminalPage(
        controller: gp,
        machineId: m.id,
        label: '${m.user.isEmpty ? '' : '${m.user}@'}${m.host}',
        terminal: terminal,
        onShowAsServer: asServer == null ? null : (id) => asServer(m, id),
      ),
    ),
  );
  // GoProxy notices a moment later that the window is gone.
  await Future<void>.delayed(const Duration(milliseconds: 700));
}

String _terminalLabel(GpMachine m) =>
    m.terminals.isEmpty ? 'Terminal' : 'Back to terminal';

// ---- list -------------------------------------------------------------------

/// GoProxy → PCs: every Remote PC with its status and quick actions. While
/// it is shown the list is read again and again, and the PCs are checked as
/// often as GoProxy's settings say (needs a web session; never prompts).
class PcListTab extends StatefulWidget {
  const PcListTab({
    super.key,
    required this.controller,
    required this.onOpenPc,
    this.onImportPcs,
    this.onRefreshPc,
    this.onTerminalAsServer,
    this.onOpenDsh,
  });

  final GoProxyController controller;
  final Future<void> Function(GpMachine machine) onOpenPc;

  /// Lets the user choose what becomes a server; says what became of it.
  final Future<String?> Function()? onImportPcs;

  /// See [PcPage.onRefreshPc].
  final Future<String?> Function(GpMachine machine)? onRefreshPc;
  final TerminalAsServer? onTerminalAsServer;

  /// Opens the PC's DSH web UI in codeview (importing it first when needed).
  final Future<void> Function(GpMachine machine)? onOpenDsh;

  @override
  State<PcListTab> createState() => _PcListTabState();
}

class _PcListTabState extends State<PcListTab> with GpWhileShown {
  List<GpMachine>? _machines;
  String? _error;
  Timer? _autoCheck;
  bool _checking = false;

  GoProxyController get _gp => widget.controller;

  @override
  List<GpRead> get reads => [(every: const Duration(seconds: 30), read: _load)];

  @override
  void onShown() => _planCheck();

  @override
  void onHidden() => _autoCheck?.cancel();

  /// GoProxy's setting: 0 = no checks. Read each time, as it can change.
  int get _checkEvery => _gp.state?.machineCheckSec ?? 60;

  void _planCheck() {
    _autoCheck?.cancel();
    final wait = Duration(seconds: _checkEvery > 0 ? _checkEvery : 60);
    _autoCheck = Timer(wait, () async {
      if (_checkEvery > 0) await _autoRun();
      if (mounted && isShown) _planCheck();
    });
  }

  Future<void> _load() async {
    if (_machines == null && _error != null) setState(() => _error = null);
    try {
      final machines = await _gp.api.machines();
      if (mounted) {
        setState(() {
          _machines = machines;
          _error = null;
        });
      }
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// GoProxy's periodic check: confirmed PCs one after another, only with
  /// an existing web session (no password prompt from a timer).
  Future<void> _autoRun() async {
    if (_checking || !_gp.hasWebSession) return;
    _checking = true;
    try {
      for (final m in _machines ?? const <GpMachine>[]) {
        // Without a web login no other PC can be checked either.
        if (!_gp.hasWebSession || !isShown) break;
        if (!m.confirmed) continue;
        try {
          await _gp.withWeb(
            () async => null,
            (web, _) => web.checkMachine(m.id, auto: true),
          );
        } on GoProxyException {
          // It shows up as this PC's status; the others are checked.
        }
      }
      await _load();
    } finally {
      _checking = false;
    }
  }

  Future<void> _openPage(GpMachine m) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PcPage(
          controller: _gp,
          machineId: m.id,
          onOpenPc: widget.onOpenPc,
          onOpenDsh: widget.onOpenDsh,
          onRefreshPc: widget.onRefreshPc,
          onTerminalAsServer: widget.onTerminalAsServer,
        ),
      ),
    );
    await _load();
  }

  /// Shows what changes on each PC, then updates opencode and DSH on all.
  Future<void> _updateAll() async {
    await _load();
    final pcs = [
      for (final m in _machines ?? const <GpMachine>[])
        if (m.confirmed) m,
    ];
    if (!mounted) return;
    final plans = [for (final m in pcs) _updatePlan(m)];
    final busy = pcs.any((m) => m.online && m.work.isNotEmpty);
    final any = plans.any((p) => p.news);
    final rows = [
      for (final (i, m) in pcs.indexed) ...[
        const SizedBox(height: 8),
        Text(m.name, style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final line in plans[i].lines) Text(line),
        if (m.online && m.work.isNotEmpty)
          Text(
            'Working now: ${[for (final e in m.work.entries) '${_programs[e.key] ?? e.key}, ${_workText(e.value)}'].join(' · ')}',
          ),
      ],
    ];
    _Busy? how;
    if (any && busy) {
      how = await _askBusy(
        context,
        title: 'Update everything',
        body: rows,
        canWait: true,
      );
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Update everything'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rows,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(any ? 'Cancel' : 'Close'),
            ),
            if (any)
              FilledButton(
                key: const Key('goproxy-update-all-ok'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Update'),
              ),
          ],
        ),
      );
      if (ok == true) how = _Busy.now;
    }
    if (how == null || !mounted) return;
    final rowsDone = await gpWeb(
      context,
      _gp,
      (web, _) => web.updateAllMachines(whenIdle: how == _Busy.whenIdle),
      verb: 'Update',
    );
    if (rowsDone == null || !mounted) return;
    final started = [
      for (final r in rowsDone)
        if (r.skipped.isEmpty) r.name,
    ];
    final left = [
      for (final r in rowsDone)
        if (r.skipped.isNotEmpty) '${r.name} (${r.skipped})',
    ];
    gpSnack(
      context,
      [
        if (started.isEmpty)
          'Nothing was started.'
        else
          'Started on ${started.join(', ')}.',
        if (left.isNotEmpty) 'Left out: ${left.join(', ')}.',
      ].join(' '),
    );
    await _load();
  }

  Future<void> _addPc() async {
    final added = await Navigator.of(context).push<GpMachine>(
      MaterialPageRoute(builder: (_) => AddPcPage(controller: _gp)),
    );
    await _load();
    if (added != null && mounted) await _openPage(added);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final machines = _machines;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('goproxy-add-pc'),
        heroTag: 'goproxy-add-pc',
        onPressed: _addPc,
        icon: const Icon(Icons.add),
        label: const Text('Add PC'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          children: [
            if (_error != null && machines != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
            if (widget.onImportPcs != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton.tonalIcon(
                  key: const Key('goproxy-import-all'),
                  onPressed: () async {
                    final summary = await widget.onImportPcs!();
                    if (summary != null && context.mounted) {
                      gpSnack(context, summary);
                    }
                  },
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Import to codeview'),
                ),
              ),
            if (machines != null && machines.any((m) => m.confirmed))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton.icon(
                  key: const Key('goproxy-update-all'),
                  onPressed: _updateAll,
                  icon: const Icon(Icons.system_update_alt_rounded),
                  label: const Text('Update everything'),
                ),
              ),
            if (machines == null) GpWaiting(problem: _error, onRetry: _load),
            if (machines != null && machines.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No Remote PCs yet. Add one with "Add PC".'),
              ),
            for (final m in machines ?? const <GpMachine>[])
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  key: Key('goproxy-pc-${m.id}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _openPage(m),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.computer_rounded,
                              color: m.online ? _okColor() : scheme.outline,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                m.name,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            machineStatusBadge(m, scheme),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            '${m.user.isEmpty ? '' : '${m.user}@'}${m.host}'
                                '${m.port == 22 ? '' : ':${m.port}'}',
                            if (m.checked != null && !m.online) 'offline',
                            if (m.system.isNotEmpty) m.system,
                            _opencodeLine(m),
                            if (m.checked != null)
                              'checked ${fmtAgo(m.checked!)}',
                          ].join(' · '),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (m.online)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 6,
                              children: [
                                m.connected
                                    ? gpChip('Connected to GoProxy', _okColor())
                                    : gpChip('Not connected', scheme.outline),
                                m.webUiOn && m.webUiHost == '0.0.0.0'
                                    ? gpChip('Web UI on', _okColor())
                                    : gpChip('Web UI off', scheme.outline),
                              ],
                            ),
                          ),
                        if (m.error.isNotEmpty && !m.online)
                          Text(
                            m.error,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.error,
                            ),
                          ),
                        Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              key: Key('goproxy-terminal-${m.id}'),
                              onPressed: m.confirmed
                                  ? () async {
                                      await openTerminal(
                                        context,
                                        _gp,
                                        m,
                                        m.lastTerminal,
                                        asServer: widget.onTerminalAsServer,
                                      );
                                      await _load();
                                    }
                                  : null,
                              icon: const Icon(
                                Icons.terminal_rounded,
                                size: 18,
                              ),
                              label: Text(_terminalLabel(m)),
                            ),
                            TextButton.icon(
                              key: Key('goproxy-check-${m.id}'),
                              onPressed: m.confirmed
                                  ? () async {
                                      await gpWeb(
                                        context,
                                        _gp,
                                        (web, _) => web.checkMachine(m.id),
                                        verb: 'Check',
                                      );
                                      await _load();
                                    }
                                  : null,
                              icon: const Icon(Icons.sync_rounded, size: 18),
                              label: const Text('Check'),
                            ),
                            if (m.webUiOpenable)
                              FilledButton(
                                key: Key('goproxy-open-pc-${m.id}'),
                                onPressed: () => widget.onOpenPc(m),
                                child: const Text('Open'),
                              ),
                            if (m.dshRunning && widget.onOpenDsh != null)
                              FilledButton.tonal(
                                key: Key('goproxy-open-dsh-${m.id}'),
                                onPressed: () => widget.onOpenDsh!(m),
                                child: const Text('DSH'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---- PC page -------------------------------------------------------------------

/// One Remote PC — the web UI's PC page: key confirmation, overview, live
/// job, opencode setup and single steps, wait for the first answer, models,
/// web UI, usage, activity, remove.
class PcPage extends StatefulWidget {
  const PcPage({
    super.key,
    required this.controller,
    required this.machineId,
    required this.onOpenPc,
    this.onOpenDsh,
    this.onRefreshPc,
    this.onTerminalAsServer,
    this.jobPollEvery = const Duration(seconds: 3),
  });

  final GoProxyController controller;
  final String machineId;
  final Future<void> Function(GpMachine machine) onOpenPc;

  /// Opens the PC's DSH web UI in codeview (importing it first when needed).
  final Future<void> Function(GpMachine machine)? onOpenDsh;

  /// Re-imports the Remote PCs into codeview (after DSH setup or restart,
  /// so the drawer has the DSH server); returns a summary.

  /// An action changed where the PC's web UIs are: updates what codeview has
  /// of them already; says what became of it (null: nothing to say).
  final Future<String?> Function(GpMachine machine)? onRefreshPc;
  final TerminalAsServer? onTerminalAsServer;
  final Duration jobPollEvery;

  @override
  State<PcPage> createState() => _PcPageState();
}

class _PcPageState extends State<PcPage> with GpWhileShown {
  /// Why the models are not there ('' = nothing is wrong).
  String _modelsProblem = '';

  GpMachineDetail? _detail;
  String? _error;

  // Job being followed.
  String? _jobId;
  String _jobAction = '';
  String _jobLabel = '';
  GpJob? _job;
  Timer? _jobTimer;

  /// A read of the job is under way (one at a time).
  bool _polling = false;

  /// Reads of the job that failed one after another, and why the last one
  /// did; after [_jobFailsMax] codeview stops and says so.
  int _jobFails = 0;
  String _jobProblem = '';
  static const _jobFailsMax = 5;
  bool get _jobLost => _jobFails >= _jobFailsMax;

  /// The running job changes where DSH's web UI is: codeview's server
  /// follows when it finishes well.
  bool _refreshAfterJob = false;

  // Models section.
  GpMachineModels? _models;
  final Set<String> _modelsOn = {};
  String _defaultModel = '';
  bool _modelsDirty = false;
  String _modelFilter = '';

  // Web UI section: what the PC has, until the user changes it here.
  bool? _webLanEdit;
  bool _webPortEdited = false;
  final _webPort = TextEditingController();
  String? _shownPassword;

  // Usage section.
  GpUser? _user;
  GpStats? _today;
  GpStats? _week;

  // Remove section.
  bool _removeKey = true;

  /// The setup ('setup', 'dsh-setup') whose dialog is about to open.
  String _preparing = '';

  final _scroll = ScrollController();

  /// Sections the user opened or closed; the list drops the ones far off the
  /// screen, and they come back as they were.
  final Map<String, bool> _sections = {};

  /// The action's card is near the top; the button may be far below.
  void _showJobCard() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  GoProxyController get _gp => widget.controller;
  GpMachine? get _m => _detail?.machine;
  bool get _busy => _jobId != null && !_jobLost && !(_job?.done ?? false);

  @override
  List<GpRead> get reads => const [];

  @override
  void onShown() {
    _load();
    if (_busy) _pollJob();
  }

  @override
  void dispose() {
    _jobTimer?.cancel();
    _webPort.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_detail == null && _error != null) setState(() => _error = null);
    try {
      final detail = await _gp.api.machine(widget.machineId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _error = null;
        // An edit the PC has by now (it was applied) is none any more.
        if (_webLanEdit == _webLanOf(detail.machine)) _webLanEdit = null;
        final port = '${detail.machine.webUiPort}';
        if (_webPort.text.trim() == port) _webPortEdited = false;
        if (!_webPortEdited && _webPort.text != port) _webPort.text = port;
      });
      // An action started somewhere else (or by its wait's end) is followed
      // too; only a web login may read it.
      final running = detail.machine.job;
      if (running != null && _jobId == null && _gp.hasWebSession) {
        _follow(
          running.id,
          running.action,
          _jobs[running.action]?.$1 ?? running.action,
        );
      }
      _loadUsage(detail.machine);
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static bool _webLanOf(GpMachine m) => m.webUiHost == '0.0.0.0' || m.webUiLan;

  Future<void> _loadUsage(GpMachine m) async {
    try {
      final users = await _gp.api.users();
      final user =
          users.where((u) => u.id == m.consoleUserId).firstOrNull ??
          users.where((u) => u.name == 'opencode on ${m.name}').firstOrNull;
      if (user == null || !mounted) {
        if (mounted) setState(() => _user = null);
        return;
      }
      final now = DateTime.now();
      final sinceMidnight = now
          .difference(DateTime(now.year, now.month, now.day))
          .inMinutes;
      final hoursToday = (sinceMidnight / 60).ceil().clamp(1, 24);
      final results = await Future.wait([
        _gp.api.stats(hours: hoursToday, userId: user.id),
        _gp.api.stats(hours: 168, userId: user.id),
      ]);
      if (!mounted) return;
      setState(() {
        _user = user;
        _today = results[0];
        _week = results[1];
      });
    } on GoProxyException {
      // Usage is optional (user management may be off).
    }
  }

  Future<void> _loadModels() async {
    if (_modelsProblem.isNotEmpty) setState(() => _modelsProblem = '');
    final GpMachineModels models;
    try {
      models = await _gp.api.machineModels(widget.machineId);
    } on GoProxyException catch (e) {
      if (!mounted) return;
      setState(() => _modelsProblem = gpOlder(e) ?? e.message);
      gpSnack(context, _modelsProblem);
      return;
    }
    if (!mounted) return;
    setState(() {
      _models = models;
      _modelsOn
        ..clear()
        ..addAll(models.items.where((x) => x.on).map((x) => x.id));
      _defaultModel = models.defaultModel.isNotEmpty
          ? models.defaultModel
          : models.suggested;
      if (_defaultModel.isNotEmpty) _modelsOn.add(_defaultModel);
      _modelsDirty = false;
    });
  }

  // ---- jobs ----

  /// Starts [action] ([start] sends it; its `idle` = wait until the PC is
  /// idle) and follows its job. Asks first when it would stop a running
  /// answer; [canWait] false = GoProxy runs it only at once.
  Future<void> _startJob(
    String action,
    Future<String> Function(GoProxyClient web, String? password, bool idle)
    start, {
    String? label,
    bool refreshAfter = false,
    bool canWait = true,
  }) async {
    if (_busy) {
      gpSnack(context, 'Another action is running on this PC');
      return;
    }
    final name = label ?? _jobs[action]!.$1;
    final how = await _mayInterrupt(action, name, canWait: canWait);
    if (how == null || !mounted) return;
    final idle = how == _Busy.whenIdle;
    final jobId = await gpWeb(
      context,
      _gp,
      (web, password) => start(web, password, idle),
      verb: name,
    );
    if (jobId == null || !mounted) return;
    if (idle) {
      gpSnack(context, '$name starts when the PC is idle.');
      _showJobCard();
      await _load();
      return;
    }
    _showJobCard();
    await _follow(jobId, action, name, refreshAfter: refreshAfter);
  }

  Future<void> _follow(
    String jobId,
    String action,
    String label, {
    bool refreshAfter = false,
  }) async {
    setState(() {
      _jobId = jobId;
      _jobAction = action;
      _jobLabel = label;
      _job = null;
      _refreshAfterJob = refreshAfter;
    });
    await _readJob();
  }

  /// Reads the job now and every few seconds until it is done.
  Future<void> _readJob() async {
    setState(() {
      _jobFails = 0;
      _jobProblem = '';
    });
    _jobTimer?.cancel();
    _jobTimer = Timer.periodic(widget.jobPollEvery, (_) {
      if (isShown) _pollJob();
    });
    await _pollJob();
  }

  /// "Try again" on a job codeview could not follow; the web login may be
  /// over, so this may ask for the password.
  Future<void> _followAgain() async {
    if (!_gp.hasWebSession) {
      final jobId = _jobId;
      if (jobId == null) return;
      final job = await gpWeb(
        context,
        _gp,
        (web, _) => web.machineJob(widget.machineId, jobId),
        verb: 'Continue',
      );
      if (job == null || !mounted) return;
    }
    await _readJob();
  }

  /// Reads what the PC does now and asks when [action] would stop it. Null
  /// = cancelled. A PC that cannot be read is not asked about: the action
  /// itself then says why.
  Future<_Busy?> _mayInterrupt(
    String action,
    String label, {
    required bool canWait,
  }) async {
    final stops = _jobs[action]?.$2 ?? const <String>{};
    if (stops.isEmpty) return _Busy.now;
    final GpMachine m;
    try {
      m = (await _gp.api.machine(widget.machineId)).machine;
    } on GoProxyException {
      return _Busy.now;
    }
    final busy = [
      for (final e in m.work.entries)
        if (stops.contains(e.key)) e,
    ];
    if (busy.isEmpty) return _Busy.now;
    if (!mounted) return null;
    return _askBusy(
      context,
      title: label,
      canWait: canWait,
      body: [
        for (final e in busy)
          Text(
            '${_programs[e.key]} on ${m.name} is working '
            '(${_workText(e.value)}). This action restarts it.',
          ),
      ],
    );
  }

  Future<void> _endWait(
    ({String id, String action}) job, {
    required bool now,
  }) async {
    final done = await gpWeb(context, _gp, (web, _) async {
      await web.endJobWait(widget.machineId, job.id, now: now);
      return true;
    }, verb: now ? 'Do it now' : 'Cancel');
    if (done != true || !mounted) return;
    if (now) {
      await _follow(
        job.id,
        job.action,
        _jobs[job.action]?.$1 ?? job.action,
        refreshAfter: job.action.startsWith('dsh-'),
      );
    }
    await _load();
  }

  Widget _waitingPanel(({String id, String action}) job) {
    final (name, stops) = _jobs[job.action] ?? (job.action, const <String>{});
    return Card(
      key: const Key('goproxy-waiting-panel'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                gpChip('Waits for an idle PC', Colors.amber.shade700),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Starts after 5 minutes without a request from '
              '${[for (final s in stops) _programs[s]!].join(' and ')} on this '
              'PC, within 24 hours. If GoProxy restarts before that, start it '
              'again.',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  key: const Key('goproxy-wait-now'),
                  onPressed: () => _endWait(job, now: true),
                  child: const Text('Do it now'),
                ),
                OutlinedButton(
                  key: const Key('goproxy-wait-cancel'),
                  onPressed: () => _endWait(job, now: false),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pollJob() async {
    final jobId = _jobId;
    if (jobId == null || _polling) return;
    _polling = true;
    GpJob? job;
    var problem = '';
    var gone = false;
    var fails = 1;
    try {
      job = await _gp.withWeb(
        () async => null,
        (web, _) => web.machineJob(widget.machineId, jobId),
      );
      if (job == null) {
        problem = 'The web login is over.';
        fails = _jobFailsMax; // more reads do not bring it back
      }
    } on GoProxyException catch (e) {
      problem = e.message;
      gone = e.status == 404;
    } finally {
      _polling = false;
    }
    // Another job (or none) is followed by now.
    if (!mounted || _jobId != jobId) return;
    if (job == null) {
      setState(() {
        if (gone) {
          _jobId = null;
        } else {
          _jobFails += fails;
          _jobProblem = problem;
        }
      });
      if (gone || _jobLost) _jobTimer?.cancel();
      return;
    }
    final ended = job.done && !(_job?.done ?? false);
    setState(() {
      _job = job;
      _jobFails = 0;
    });
    if (ended) await _jobEnded(job);
  }

  Future<void> _jobEnded(GpJob job) async {
    _jobTimer?.cancel();
    gpSnack(
      context,
      job.ok ? '$_jobLabel finished.' : '$_jobLabel failed: ${job.error}',
    );
    final savedModels = job.ok && _jobAction == 'models';
    final refresh = job.ok && _refreshAfterJob;
    _refreshAfterJob = false;
    try {
      await _gp.withWeb(
        () async => null,
        (web, _) => web.checkMachine(widget.machineId),
      );
    } on GoProxyException {
      // The PC's status says so.
    }
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    // Ticks that are not saved yet stay.
    if (_models != null && (savedModels || !_modelsDirty)) await _loadModels();
    _gp.refresh();
    final machine = _m;
    if (!refresh || !mounted || machine == null) return;
    final summary = await widget.onRefreshPc?.call(machine);
    if (summary != null && mounted) gpSnack(context, summary);
  }

  // ---- actions ----

  Future<void> _check() async {
    await gpWeb(
      context,
      _gp,
      (web, _) => web.checkMachine(widget.machineId),
      verb: 'Check',
    );
    await _load();
  }

  Future<void> _rename() async {
    final name = await gpPrompt(
      context,
      title: 'Rename PC',
      label: 'Name',
      initial: _m?.name ?? '',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await gpWeb(
      context,
      _gp,
      (web, _) => web.renameMachine(widget.machineId, name.trim()),
      verb: 'Rename',
    );
    await _load();
  }

  Future<void> _confirmKey(String fingerprint) async {
    final ok = await gpConfirm(
      context,
      title: 'Confirm the host key',
      body:
          'Compare this fingerprint with the one the PC shows '
          '(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub):\n\n$fingerprint',
      ok: 'It matches',
    );
    if (!ok || !mounted) return;
    await gpWeb(
      context,
      _gp,
      (web, _) => web.confirmHostKey(widget.machineId, fingerprint),
      verb: 'Confirm',
    );
    await _load();
  }

  /// What a setup dialog needs: the models, the PCs AI may use, and whether
  /// keys for all PCs exist. Null = the page is gone, or [setup] is already
  /// being prepared.
  Future<({List<GpMachine> pcs, bool allSupported})?> _prepare(
    String setup,
  ) async {
    if (_preparing.isNotEmpty) return null;
    setState(() => _preparing = setup);
    try {
      final (pcs, allSupported, _) = await (
        gpCall(context, _gp.api.machines),
        _gp.api.supportsAllPcsMcp(),
        _models == null ? _loadModels() : Future<void>.value(),
      ).wait;
      if (!mounted) return null;
      return (
        pcs: [
          for (final x in pcs ?? const <GpMachine>[])
            if (x.confirmed) x,
        ],
        allSupported: allSupported,
      );
    } finally {
      if (mounted) setState(() => _preparing = '');
    }
  }

  Future<void> _setup() async {
    final facts = await _prepare('setup');
    final m = _m;
    if (facts == null || m == null || !mounted) return;
    final (:pcs, :allSupported) = facts;
    final result = await showDialog<_SetupChoice>(
      context: context,
      builder: (_) => _SetupDialog(
        machine: m,
        models: _models,
        hasPassword: m.webUiLan || m.webUiHost == '0.0.0.0',
        pcs: pcs,
        allSupported: allSupported,
      ),
    );
    if (result == null || !mounted) return;
    final mcp = _mcpFields(
      result.mcp,
      current: _McpChoice(all: m.mcpAllMachines, pcs: {...m.mcpMachines}),
      allSupported: allSupported,
      allPcIds: [for (final x in pcs) x.id],
    );
    final gives = mcp.isNotEmpty && (result.mcp?.gives ?? false);
    await _startJob('setup', canWait: false, (web, adminPassword, _) async {
      if (gives) await _ensureMcpOn(web, adminPassword);
      return web.startMachineAction(
        widget.machineId,
        'setup',
        body: {
          'password': result.password,
          'port': result.port,
          'defaultModel': result.defaultModel,
          // AI access to Remote PCs: makes (or with [] removes) the PC's
          // own MCP key; GoProxy's re-check reads adminPassword (the
          // body's password is the web UI password).
          ...mcp,
          if (gives) 'adminPassword': ?adminPassword,
        },
      );
    });
  }

  /// GoProxy's MCP server must be on before a setup can make an MCP key:
  /// turned on here (codeview configures the access by itself).
  Future<void> _ensureMcpOn(GoProxyClient web, String? password) async {
    final mcp = await web.mcp();
    if (mcp.enabled) return;
    await web.setMcp(enabled: true, password: password);
    if (mounted) {
      gpSnack(context, 'Turned on AI access to Remote PCs (MCP) in GoProxy.');
    }
  }

  /// Set up DSH (also "Connect to GoProxy"): install when missing, connect,
  /// default model, web UI, AI access to Remote PCs — one job.
  Future<void> _dshSetup() async {
    final facts = await _prepare('dsh-setup');
    final m = _m;
    if (facts == null || m == null || !mounted) return;
    final (:pcs, :allSupported) = facts;
    final result = await showDialog<_DshSetupChoice>(
      context: context,
      builder: (_) => _DshSetupDialog(
        machine: m,
        models: _models,
        pcs: pcs,
        allSupported: allSupported,
      ),
    );
    if (result == null || !mounted) return;
    final mcp = _mcpFields(
      result.mcp,
      current: _McpChoice(all: m.dshMcpAllMachines, pcs: {...m.dshMcpMachines}),
      allSupported: allSupported,
      allPcIds: [for (final x in pcs) x.id],
    );
    final gives = mcp.isNotEmpty && (result.mcp?.gives ?? false);
    await _startJob(
      'dsh-setup',
      label: m.dshInstalled && !m.dshConnected
          ? 'Connect DSH to GoProxy'
          : null,
      canWait: false,
      (web, adminPassword, _) async {
        if (gives) await _ensureMcpOn(web, adminPassword);
        return web.startMachineAction(
          widget.machineId,
          'dsh-setup',
          body: {
            'port': result.port,
            'localOnly': result.localOnly,
            if (result.defaultModel.isNotEmpty)
              'defaultModel': result.defaultModel,
            ...mcp,
            if (gives) 'adminPassword': ?adminPassword,
          },
        );
      },
      refreshAfter: true,
    );
  }

  Future<void> _single(
    String action,
    String label, {
    String? confirm,
    bool refreshAfter = false,
  }) async {
    if (confirm != null &&
        !await gpConfirm(
          context,
          title: label,
          body: confirm,
          ok: label,
          danger: action.endsWith('disconnect'),
        )) {
      return;
    }
    if (!mounted) return;
    await _startJob(
      action,
      label: label,
      canWait: action != 'dsh-disconnect',
      (web, _, idle) => web.startMachineAction(
        widget.machineId,
        action,
        body: {if (idle) 'whenIdle': true},
      ),
      refreshAfter: refreshAfter,
    );
  }

  Future<void> _setHeaderTimeout(int seconds) => _startJob(
    'headertimeout',
    (web, _, idle) =>
        web.setMachineHeaderTimeout(widget.machineId, seconds, whenIdle: idle),
  );

  Future<void> _saveModels() => _startJob(
    'models',
    (web, _, idle) => web.setMachineModels(
      widget.machineId,
      _modelsOn.toList(),
      defaultModel: _defaultModel,
      whenIdle: idle,
    ),
  );

  Future<void> _setWebUi({
    required bool lan,
    required int port,
    String? password,
  }) => _startJob(
    'webui',
    (web, _, idle) => web.setMachineWebUi(
      widget.machineId,
      lan: lan,
      port: port,
      password: password,
      whenIdle: idle,
    ),
  );

  Future<void> _applyWebUi(GpMachine m) async {
    final port = int.tryParse(_webPort.text.trim());
    if (port == null || port < 1 || port > 65535) {
      gpSnack(context, 'Enter a valid port');
      return;
    }
    await _setWebUi(lan: _webLanEdit ?? _webLanOf(m), port: port);
  }

  Future<void> _newWebPassword() async {
    final password = await gpPrompt(
      context,
      title: 'New web UI password',
      label: '8 to 128 characters (user "opencode")',
      obscure: true,
      ok: 'Set',
    );
    if (password == null || password.length < 8 || !mounted) {
      if (password != null && mounted) {
        gpSnack(context, 'Use at least 8 characters');
      }
      return;
    }
    // Only the password changes: the rest stays as the PC has it.
    final m = _m;
    if (m == null) return;
    await _setWebUi(lan: _webLanOf(m), port: m.webUiPort, password: password);
  }

  Future<void> _showWebPassword() async {
    final answer = await gpWeb(
      context,
      _gp,
      (web, adminPassword) async => (
        password: await web.webUiPassword(
          widget.machineId,
          adminPassword: adminPassword,
        ),
      ),
      verb: 'Show',
    );
    if (answer == null || !mounted) return; // cancelled or failed
    final password = answer.password;
    if (password == null) {
      gpSnack(context, 'No web UI password is set on this PC');
      return;
    }
    setState(() => _shownPassword = password);
  }

  Future<void> _revoke() async {
    final user = _user;
    if (user == null) return;
    if (!await gpConfirm(
      context,
      title: 'Revoke sign-in',
      body: 'opencode on this PC signs out of GoProxy until it connects again.',
      ok: 'Revoke',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    await gpWeb(context, _gp, (web, _) => web.consoleRevoke(user.id));
    await _load();
  }

  Future<void> _remove() async {
    final m = _m;
    if (m == null) return;
    if (!await gpConfirm(
      context,
      title: 'Remove ${m.name}',
      body: _removeKey
          ? 'GoProxy removes its key from the PC, then forgets the PC.'
          : 'GoProxy forgets the PC (its key stays on the PC).',
      ok: 'Remove',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    final done = await gpWeb(context, _gp, (web, _) async {
      await web.deleteMachine(widget.machineId, removeKey: _removeKey);
      return true;
    }, verb: 'Remove');
    if (done == true && mounted) Navigator.of(context).pop();
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    final m = _m;
    return Scaffold(
      appBar: AppBar(
        title: Text(m?.name ?? 'Remote PC'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: m == null
          ? GpWaiting(problem: _error, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                key: const Key('goproxy-pc-list'),
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                children: [
                  ..._keyAlert(m),
                  _overview(m),
                  if (m.waitingJob != null) _waitingPanel(m.waitingJob!),
                  if (_jobId != null) _jobPanel(),
                  _opencodeSection(m),
                  _dshSection(m),
                  _modelsSection(m),
                  _webUiSection(m),
                  _usageSection(m),
                  _activitySection(),
                  _removeSection(m),
                ],
              ),
            ),
    );
  }

  Widget _card(
    String title, {
    required List<Widget> children,
    bool open = false,
    Key? key,
    ValueChanged<bool>? onExpansionChanged,
  }) => Card(
    key: Key('goproxy-pc-section-$title'),
    margin: const EdgeInsets.only(bottom: 8),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: key,
      initiallyExpanded: _sections[title] ?? open,
      onExpansionChanged: (open) {
        _sections[title] = open;
        onExpansionChanged?.call(open);
      },
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  Widget _fact(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );

  List<Widget> _keyAlert(GpMachine m) {
    if (m.confirmed && !m.hostKeyChanged) return const [];
    final changed = m.hostKeyChanged;
    final fp = m.pendingFingerprint.isNotEmpty
        ? m.pendingFingerprint
        : m.fingerprint;
    final color = changed
        ? Theme.of(context).colorScheme.error
        : Colors.amber.shade700;
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              changed
                  ? "This PC's identity changed. Only confirm the new key if "
                        'you changed the PC (reinstall, new SSH keys).'
                  : "Confirm this is the PC's key before GoProxy uses it.",
            ),
            const SizedBox(height: 6),
            SelectableText(
              fp,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                key: const Key('goproxy-confirm-key'),
                onPressed: fp.isEmpty ? null : () => _confirmKey(fp),
                child: Text(changed ? 'Confirm new key' : 'Confirm key'),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _overview(GpMachine m) {
    final scheme = Theme.of(context).colorScheme;
    final blocker = webUiBlocker(m);
    return _card(
      'Overview',
      open: true,
      children: [
        Row(children: [machineStatusBadge(m, scheme)]),
        const SizedBox(height: 6),
        _fact('Address', '${m.user}@${m.host}:${m.port}'),
        if (m.system.isNotEmpty) _fact('System', m.system),
        _fact('opencode', _opencodeLine(m)),
        if (m.checked != null) _fact('Last checked', fmtAgo(m.checked!)),
        if (m.fingerprint.isNotEmpty) _fact('Host key', m.fingerprint),
        if (m.error.isNotEmpty)
          Text(m.error, style: TextStyle(color: scheme.error)),
        for (final t in m.terminals) _keptTerminal(m, t),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.tonalIcon(
              key: const Key('goproxy-pc-terminal'),
              onPressed: m.confirmed
                  ? () => _terminal(m, m.lastTerminal)
                  : null,
              icon: const Icon(Icons.terminal_rounded),
              label: Text(_terminalLabel(m)),
            ),
            if (m.terminals.isNotEmpty)
              OutlinedButton(
                key: const Key('goproxy-pc-terminal-new'),
                onPressed: m.confirmed ? () => _terminal(m, '') : null,
                child: const Text('New terminal'),
              ),
            FilledButton.tonalIcon(
              onPressed: blocker.isEmpty ? () => widget.onOpenPc(m) : null,
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open web UI'),
            ),
            OutlinedButton.icon(
              key: const Key('goproxy-pc-check'),
              onPressed: m.confirmed ? _check : null,
              icon: const Icon(Icons.sync_rounded),
              label: const Text('Check now'),
            ),
            OutlinedButton.icon(
              key: const Key('goproxy-pc-rename'),
              onPressed: _rename,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Rename'),
            ),
          ],
        ),
        if (blocker.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Web UI: $blocker',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
      ],
    );
  }

  Future<void> _terminal(GpMachine m, String id) async {
    await openTerminal(
      context,
      _gp,
      m,
      id,
      asServer: widget.onTerminalAsServer,
    );
    await _load();
  }

  Widget _keptTerminal(GpMachine m, GpTerminal t) => Row(
    children: [
      Expanded(
        child: Text(
          t.open || t.left == null
              ? 'Terminal, open now'
              : 'Terminal, left ${fmtAgo(t.left!)}',
        ),
      ),
      TextButton(
        key: Key('goproxy-terminal-go-${t.id}'),
        onPressed: m.confirmed ? () => _terminal(m, t.id) : null,
        child: const Text('Open'),
      ),
      TextButton(
        key: Key('goproxy-terminal-end-${t.id}'),
        onPressed: () async {
          if (await gpEndTerminal(
            context,
            _gp,
            machineId: m.id,
            name: m.name,
            terminal: t.id,
          )) {
            await _load();
          }
        },
        child: const Text('End'),
      ),
    ],
  );

  Widget _jobPanel() {
    final scheme = Theme.of(context).colorScheme;
    final job = _job;
    final done = job?.done ?? false;
    final lost = !done && _jobLost;
    void close() {
      _jobTimer?.cancel();
      setState(() => _jobId = null);
    }

    return Card(
      key: const Key('goproxy-job-panel'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _jobLabel,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (done)
                  gpChip(
                    job!.ok ? 'Done' : 'Failed',
                    job.ok ? _okColor() : scheme.error,
                  )
                else if (!lost)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (done || lost)
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: close,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (lost) ...[
              Text(
                'Cannot follow this job',
                style: TextStyle(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text('$_jobProblem\nIt may still run on the PC.'),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  key: const Key('goproxy-job-again'),
                  onPressed: _followAgain,
                  child: const Text('Try again'),
                ),
              ),
            ],
            if (!lost || (job != null && job.lines.isNotEmpty))
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  reverse: true,
                  child: SelectableText(
                    (job == null || job.lines.isEmpty)
                        ? 'Waiting for output…'
                        : job.lines.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: Color(0xFFE2E8F0),
                    ),
                  ),
                ),
              ),
            if (done && !job!.ok && job.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(job.error, style: TextStyle(color: scheme.error)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _opencodeSection(GpMachine m) {
    final usable = m.online && m.confirmed && !_busy;
    final installed = m.opencodeVersion.isNotEmpty;
    final state = m.checked == null
        ? 'Not checked yet'
        : !m.online
        ? 'Offline'
        : !installed
        ? 'Not installed'
        : m.opencodeTooOld
        ? 'Installed ${m.opencodeVersion}. That is OpenCode 1 — update it.'
        : m.connected
        ? 'Connected to GoProxy · '
              '${m.lastUsed == null ? 'not used yet' : 'last used ${fmtAgo(m.lastUsed!)}'}'
        : 'Installed ${m.opencodeVersion}';
    final current = m.headerTimeoutSec;
    final choices = <int>{
      0,
      300,
      600,
      900,
      1200,
      1800,
      if (current > 0) current,
    }.toList()..sort();
    return _card(
      'opencode',
      open: true,
      children: [
        Text(
          m.opencodeUpdate.isEmpty
              ? state
              : '$state · ${m.opencodeUpdate} available',
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const Key('goproxy-pc-setup'),
          onPressed: usable && _preparing.isEmpty ? _setup : null,
          icon: _preparing == 'setup'
              ? const GpBusy()
              : const Icon(Icons.auto_fix_high_rounded),
          label: const Text('Setup OpenCode'),
        ),
        const SizedBox(height: 4),
        Text(
          'Installs or updates OpenCode 2, connects it to GoProxy, sets its '
          'default model and turns on its web UI.',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          initiallyExpanded: _sections['Single steps'] ?? false,
          onExpansionChanged: (open) => _sections['Single steps'] = open,
          title: const Text('Single steps'),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  key: const Key('goproxy-pc-install'),
                  onPressed: usable && !installed
                      ? () => _single('install', 'Install')
                      : null,
                  child: const Text('Install'),
                ),
                OutlinedButton(
                  key: const Key('goproxy-pc-update'),
                  onPressed: usable && installed
                      ? () => _single(
                          'update',
                          m.opencodeTooOld ? 'Update to OpenCode 2' : 'Update',
                          confirm: m.opencodeTooOld
                              ? 'Installs OpenCode 2 and keeps the old program '
                                    'as a backup.'
                              : null,
                        )
                      : null,
                  child: const Text('Update'),
                ),
                OutlinedButton(
                  key: const Key('goproxy-pc-connect'),
                  onPressed:
                      usable && installed && !m.connected && !m.opencodeTooOld
                      ? () => _single(
                          'connect',
                          'Connect',
                          confirm: 'Signs opencode on this PC in to GoProxy.',
                        )
                      : null,
                  child: const Text('Connect'),
                ),
                OutlinedButton(
                  key: const Key('goproxy-pc-disconnect'),
                  onPressed: usable && m.connected
                      ? () => _single(
                          'disconnect',
                          'Disconnect',
                          confirm:
                              'opencode on this PC stops using GoProxy (it is '
                              'not removed).',
                        )
                      : null,
                  child: const Text('Disconnect'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Wait for the first answer',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        DropdownButton<int>(
          key: const Key('goproxy-pc-header-timeout'),
          isExpanded: true,
          value: current,
          items: [
            for (final c in choices)
              DropdownMenuItem(
                value: c,
                child: Text(c == 0 ? 'Same as Settings' : '${c ~/ 60} min'),
              ),
          ],
          onChanged: !m.confirmed || _busy
              ? null
              : (v) {
                  if (v != null && v != current) _setHeaderTimeout(v);
                },
        ),
        if (_detail!.headerTimeoutEffectiveSec > 0)
          Text(
            'opencode here waits ${_detail!.headerTimeoutEffectiveSec ~/ 60} min',
            style: Theme.of(context).textTheme.labelSmall,
          ),
      ],
    );
  }

  Widget _dshSection(GpMachine m) {
    final usable = m.online && m.confirmed && !_busy;
    final installed = m.dshInstalled;
    final status = m.checked == null
        ? 'Not checked yet'
        : !m.online
        ? 'Offline'
        : !installed
        ? 'Not installed'
        : m.dshConnected && !m.dshOverridden
        ? 'Connected to GoProxy · '
              '${m.dshLastUsed == null ? 'not used yet' : 'last used ${fmtAgo(m.dshLastUsed!)}'}'
        : 'Installed ${m.dshVersion}'
              '${m.dshNode.isEmpty ? '' : ' · Node ${m.dshNode}'}'
              ' · not connected to GoProxy';
    final web = !installed || !m.online
        ? null
        : m.dshOpenable
        ? 'Web UI on ${m.dshListen}'
        : m.dshThroughGoProxy
        ? 'Web UI on the PC itself, opened through GoProxy'
        : 'Web UI not running';
    final open = installed && m.dshConnected && m.dshRunning;
    final back = m.dshPrevious;
    final wentBack = back.isNotEmpty && back == m.dshSkipVersion;
    final newer = m.dshUpdate.isEmpty
        ? ''
        : m.dshUpdate == m.dshSkipVersion
        ? ' · ${m.dshUpdate} available, you went back from it'
        : ' · ${m.dshUpdate} available';
    final setupLabel = installed && !m.dshConnected
        ? 'Connect to GoProxy'
        : open
        ? 'Set up again'
        : 'Set up DSH';
    final setup = usable && _preparing.isEmpty ? _dshSetup : null;
    final setupIcon = _preparing == 'dsh-setup'
        ? const GpBusy()
        : const Icon(Icons.auto_fix_high_rounded);
    final setupButton = open
        ? OutlinedButton.icon(
            key: const Key('goproxy-pc-dsh-setup'),
            onPressed: setup,
            icon: setupIcon,
            label: Text(setupLabel),
          )
        : FilledButton.icon(
            key: const Key('goproxy-pc-dsh-setup'),
            onPressed: setup,
            icon: setupIcon,
            label: Text(setupLabel),
          );
    return _card(
      'DeepSeek Harness (DSH)',
      open: true,
      children: [
        Text('$status$newer'),
        if (web != null) Text(web),
        if (installed && m.dshOverridden) ...[
          const SizedBox(height: 8),
          GpBanner(
            'DSH cannot use GoProxy: its own web settings '
            '(~/.dsh/profiles/web/cordis.patch.yml on ${m.name}) define a '
            'provider named goproxy too. Rename or remove that one there, '
            'then restart the web UI.',
            color: Colors.amber,
            icon: Icons.warning_amber_rounded,
          ),
        ],
        if (m.dshStopsAtLogout) ...[
          const SizedBox(height: 8),
          Text('Its web UI stops when ${m.user} logs out of this PC.'),
          OutlinedButton(
            key: const Key('goproxy-pc-dsh-linger'),
            onPressed: usable
                ? () => _single('dsh-linger', 'Keep DSH running')
                : null,
            child: const Text('Keep it running'),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (open)
              FilledButton.icon(
                key: const Key('goproxy-pc-dsh-open'),
                onPressed: widget.onOpenDsh == null
                    ? null
                    : () => widget.onOpenDsh!(m),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open DSH'),
              ),
            setupButton,
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Installs DeepSeek Harness with its own Node (about 1.1 GB), '
          'connects it to GoProxy, sets its default model, gives it AI '
          'access to Remote PCs and runs its web UI.',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        if (installed) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                key: const Key('goproxy-pc-dsh-update'),
                onPressed: usable
                    ? () => _single(
                        'dsh-update',
                        'Update DSH',
                        refreshAfter: true,
                      )
                    : null,
                child: const Text('Update DSH'),
              ),
              if (back.isNotEmpty)
                OutlinedButton(
                  key: const Key('goproxy-pc-dsh-rollback'),
                  onPressed: usable
                      ? () => _single(
                          'dsh-rollback',
                          'Change to DSH $back',
                          refreshAfter: true,
                          confirm:
                              'DSH changes from ${m.dshVersion} to $back and '
                              'its web UI restarts. '
                              '${wentBack ? '' : 'Update everything then leaves ${m.dshVersion} out. '}'
                              'Sessions and settings stay.',
                        )
                      : null,
                  child: Text(
                    wentBack ? 'Use $back again' : 'Go back to $back',
                  ),
                ),
              OutlinedButton(
                key: const Key('goproxy-pc-dsh-restart'),
                onPressed: usable
                    ? () => _single(
                        'dsh-restart',
                        'Restart web UI',
                        refreshAfter: true,
                      )
                    : null,
                child: const Text('Restart web UI'),
              ),
              OutlinedButton(
                key: const Key('goproxy-pc-dsh-disconnect'),
                onPressed: usable
                    ? () => _single(
                        'dsh-disconnect',
                        'Disconnect',
                        confirm:
                            "Stops DSH's web UI and removes GoProxy's "
                            'provider and key from DSH. DSH and its chats '
                            'stay.',
                      )
                    : null,
                child: Text(
                  'Disconnect',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _modelsSection(GpMachine m) {
    final models = _models;
    final usable = m.online && m.confirmed && !_busy;
    final filter = _modelFilter.toLowerCase();
    final items = [...?models?.items]
      ..sort((a, b) {
        final onA = _modelsOn.contains(a.id), onB = _modelsOn.contains(b.id);
        if (onA != onB) return onA ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final shown = items.where(
      (x) =>
          filter.isEmpty ||
          x.name.toLowerCase().contains(filter) ||
          x.id.toLowerCase().contains(filter),
    );
    return _card(
      'Models',
      key: const Key('goproxy-pc-models'),
      onExpansionChanged: (open) {
        if (open && _models == null) _loadModels();
      },
      children: [
        if (models == null)
          GpWaiting(
            problem: _modelsProblem.isEmpty ? null : _modelsProblem,
            onRetry: _loadModels,
          )
        else ...[
          Text(
            '${_modelsOn.length} of ${models.items.length} on'
            '${_defaultModel.isEmpty ? ' · choose a default' : ''}'
            '${_modelsDirty ? ' · not saved yet' : ''}'
            '${models.set ? '' : ' · follows "Show in opencode"'}',
          ),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search models',
              isDense: true,
            ),
            onChanged: (v) => setState(() => _modelFilter = v),
          ),
          RadioGroup<String>(
            groupValue: _defaultModel,
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                _defaultModel = v;
                _modelsOn.add(v);
                _modelsDirty = true;
              });
            },
            child: Column(
              children: [
                for (final x in shown)
                  Row(
                    children: [
                      Checkbox(
                        value: _modelsOn.contains(x.id),
                        onChanged: (on) {
                          if (on == false && x.id == _defaultModel) {
                            gpSnack(context, 'The default model stays on');
                            return;
                          }
                          setState(() {
                            on == true
                                ? _modelsOn.add(x.id)
                                : _modelsOn.remove(x.id);
                            _modelsDirty = true;
                          });
                        },
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(x.name),
                            if (x.name != x.id)
                              Text(
                                x.id,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                          ],
                        ),
                      ),
                      Radio<String>(value: x.id),
                      const Text('Default'),
                    ],
                  ),
              ],
            ),
          ),
          Row(
            children: [
              TextButton(
                onPressed: () => setState(() {
                  _modelsOn
                    ..clear()
                    ..add(_defaultModel);
                  _modelsDirty = true;
                }),
                child: const Text('Turn all off'),
              ),
              const Spacer(),
              FilledButton(
                key: const Key('goproxy-pc-models-save'),
                onPressed: usable && _defaultModel.isNotEmpty
                    ? _saveModels
                    : null,
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _webUiSection(GpMachine m) {
    final usable = m.online && m.confirmed && !_busy && !m.opencodeTooOld;
    final on = m.webUiHost == '0.0.0.0';
    final state = !on
        ? 'Off'
        : m.webUiOn
        ? 'On at ${m.webUiUrl}'
        : 'Configured but not reachable';
    return _card(
      'Web UI',
      children: [
        Text(state),
        SwitchListTile(
          key: const Key('goproxy-pc-webui-lan'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Reachable from the local network'),
          value: _webLanEdit ?? _webLanOf(m),
          onChanged: usable ? (v) => setState(() => _webLanEdit = v) : null,
        ),
        TextField(
          controller: _webPort,
          onChanged: (_) => _webPortEdited = true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Port',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton(
              key: const Key('goproxy-pc-webui-apply'),
              onPressed: usable ? () => _applyWebUi(m) : null,
              child: const Text('Apply'),
            ),
            OutlinedButton(
              onPressed: usable ? _newWebPassword : null,
              child: const Text('New password'),
            ),
            OutlinedButton(
              key: const Key('goproxy-pc-webui-show'),
              onPressed: m.confirmed ? _showWebPassword : null,
              child: const Text('Show password'),
            ),
          ],
        ),
        if (_shownPassword != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    _shownPassword!,
                    key: const Key('goproxy-pc-webui-password'),
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _shownPassword!));
                    gpSnack(context, 'Copied');
                  },
                ),
                TextButton(
                  onPressed: () => setState(() => _shownPassword = null),
                  child: const Text('Hide'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Sign in as "opencode". Anyone with this password can run '
            'commands on the PC — keep it on the network only when needed.',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    );
  }

  Widget _usageSection(GpMachine m) {
    final user = _user;
    return _card(
      'Usage',
      children: [
        if (user == null)
          const Text('No GoProxy user for this PC yet (Connect creates it).')
        else ...[
          _fact('GoProxy user', user.name),
          _fact('Sign-ins', '${user.consoleSignins}'),
          if (_today != null)
            _fact(
              'Today',
              '${_today!.requests} requests · ${fmtCount(_today!.tokens)} tokens',
            ),
          if (_week != null) _fact('Last 7 days', fmtUsd(_week!.costUsd)),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: user.consoleSignins > 0 ? _revoke : null,
                child: const Text('Revoke sign-in'),
              ),
              OutlinedButton(
                onPressed: m.online && m.confirmed && !_busy
                    ? () => _single(
                        'connect',
                        'Reconnect',
                        confirm: 'Runs Connect again on this PC.',
                      )
                    : null,
                child: const Text('Reconnect'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _activitySection() {
    final scheme = Theme.of(context).colorScheme;
    final activity = _detail?.activity ?? const <GpActivity>[];
    return _card(
      'Activity',
      children: [
        if (activity.isEmpty) const Text('Nothing yet.'),
        for (final a in activity.take(100))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        a.action,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    gpChip(
                      a.result,
                      a.result == 'ok' || a.result.startsWith('exit 0 ')
                          ? _okColor()
                          : scheme.error,
                    ),
                  ],
                ),
                if (a.time != null)
                  Text(
                    a.time!.toLocal().toString().substring(0, 19),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                if (a.detail.isNotEmpty)
                  (a.action.startsWith('Command by ') ||
                          a.action.startsWith('SSH access by '))
                      ? ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Details'),
                          children: [
                            SelectableText(
                              a.detail,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        )
                      : Text(a.detail),
              ],
            ),
          ),
      ],
    );
  }

  Widget _removeSection(GpMachine m) => _card(
    'Remove',
    children: [
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _removeKey,
        onChanged: (v) => setState(() => _removeKey = v ?? false),
        title: const Text("Also remove GoProxy's key from the PC"),
      ),
      FilledButton(
        key: const Key('goproxy-pc-remove'),
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: _busy ? null : _remove,
        child: const Text('Remove PC'),
      ),
    ],
  );
}

// ---- Setup OpenCode dialog -------------------------------------------------------

/// AI access to Remote PCs (MCP) chosen in a setup dialog: all PCs (PCs
/// added later included), or the ticked ones (none = no access).
class _McpChoice {
  const _McpChoice({required this.all, required this.pcs});

  final bool all;
  final Set<String> pcs;

  bool get gives => all || pcs.isNotEmpty;

  bool sameAs(_McpChoice other) =>
      all == other.all &&
      (all || (pcs.length == other.pcs.length && pcs.containsAll(other.pcs)));
}

/// The setup request's MCP fields: all PCs (on a GoProxy without all-PCs
/// keys: every PC it has now), the ticked ones, `[]` to take the access
/// away — or nothing, leaving GoProxy's key as it is, when the choice is
/// the [current] access or there was nothing to choose from ([choice]
/// null: the PC list could not be read).
Map<String, Object?> _mcpFields(
  _McpChoice? choice, {
  required _McpChoice current,
  required bool allSupported,
  required List<String> allPcIds,
}) {
  if (choice == null || choice.sameAs(current)) return const {};
  if (choice.all) {
    return allSupported ? {'mcpAllMachines': true} : {'mcpMachines': allPcIds};
  }
  if (choice.pcs.isNotEmpty) return {'mcpMachines': choice.pcs.toList()};
  if (current.gives) return {'mcpMachines': <String>[]};
  return const {};
}

/// "AI access to Remote PCs" in a setup dialog.
class _McpAccessPicker extends StatelessWidget {
  const _McpAccessPicker({
    required this.keyPrefix,
    required this.agent,
    required this.pcs,
    required this.all,
    required this.picked,
    required this.allSupported,
    required this.onAll,
    required this.onPick,
  });

  final String keyPrefix;

  /// Who gets the access ("DSH on Office").
  final String agent;
  final List<GpMachine> pcs;
  final bool all;
  final Set<String> picked;
  final bool allSupported;
  final ValueChanged<bool> onAll;
  final void Function(String id, bool on) onPick;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'AI access to Remote PCs',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      CheckboxListTile(
        key: Key('$keyPrefix-all'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        value: all,
        title: Text(
          allSupported ? 'All PCs, also ones added later' : 'All PCs',
        ),
        subtitle: allSupported
            ? null
            : const Text('This GoProxy gives access to the PCs it has now.'),
        onChanged: (v) => onAll(v == true),
      ),
      if (!all)
        for (final pc in pcs)
          CheckboxListTile(
            key: Key('$keyPrefix-${pc.id}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: picked.contains(pc.id),
            title: Text(pc.name),
            subtitle: Text(pc.host),
            onChanged: (v) => onPick(pc.id, v == true),
          ),
      Text(
        '$agent can list these PCs, run commands on them and get short SSH '
        'logins, with its own key. codeview turns on AI access to Remote PCs '
        '(MCP) in GoProxy when it is off. Untick all to take the access '
        'away.',
        style: Theme.of(context).textTheme.labelSmall,
      ),
    ],
  );
}

class _SetupChoice {
  const _SetupChoice(this.password, this.port, this.defaultModel, this.mcp);

  final String password;
  final int port;
  final String defaultModel;

  /// Null = no PCs to choose from: leave the access as it is.
  final _McpChoice? mcp;
}

class _SetupDialog extends StatefulWidget {
  const _SetupDialog({
    required this.machine,
    required this.models,
    required this.hasPassword,
    this.pcs = const [],
    this.allSupported = false,
  });

  final GpMachine machine;
  final GpMachineModels? models;
  final bool hasPassword;

  /// Confirmed Remote PCs, for AI access through MCP.
  final List<GpMachine> pcs;

  /// GoProxy can make keys for all PCs, PCs added later included.
  final bool allSupported;

  @override
  State<_SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<_SetupDialog> {
  final _password = TextEditingController();
  late final _port = TextEditingController(text: '${widget.machine.webUiPort}');
  bool _show = false;
  late String _model = () {
    final m = widget.models;
    if (m == null || m.items.isEmpty) return '';
    if (m.defaultModel.isNotEmpty) return m.defaultModel;
    if (m.suggested.isNotEmpty) return m.suggested;
    return m.items.first.id;
  }();
  String? _problem;
  late final Set<String> _mcp = {...widget.machine.mcpMachines};
  late bool _mcpAll = widget.machine.mcpAllMachines;

  @override
  Widget build(BuildContext context) {
    final items = [...?widget.models?.items]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return AlertDialog(
      title: const Text('Setup OpenCode'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '1. Install or update OpenCode 2\n2. Connect it to GoProxy\n'
              '3. Set its default model\n4. Turn on its web UI',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('goproxy-setup-password'),
              controller: _password,
              obscureText: !_show,
              decoration: InputDecoration(
                labelText: 'Web UI password',
                helperText: widget.hasPassword
                    ? 'Leave empty to keep the current one'
                    : '8 to 128 characters (user "opencode")',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _show ? 'Hide the password' : 'Show the password',
                  icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (items.isNotEmpty)
              DropdownButtonFormField<String>(
                key: const Key('goproxy-setup-model'),
                initialValue: _model.isEmpty ? null : _model,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Default model',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final x in items)
                    DropdownMenuItem(value: x.id, child: Text(x.name)),
                ],
                onChanged: (v) => setState(() => _model = v ?? _model),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _port,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Web UI port',
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.pcs.isNotEmpty) ...[
              const SizedBox(height: 16),
              _McpAccessPicker(
                keyPrefix: 'goproxy-setup-mcp',
                agent: 'opencode on ${widget.machine.name}',
                pcs: widget.pcs,
                all: _mcpAll,
                picked: _mcp,
                allSupported: widget.allSupported,
                onAll: (v) => setState(() => _mcpAll = v),
                onPick: (id, on) =>
                    setState(() => on ? _mcp.add(id) : _mcp.remove(id)),
              ),
            ],
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _problem!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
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
          key: const Key('goproxy-setup-start'),
          onPressed: () {
            final pw = _password.text;
            final port = int.tryParse(_port.text.trim());
            if (pw.isEmpty && !widget.hasPassword) {
              setState(() => _problem = 'Choose a web UI password');
              return;
            }
            if (pw.isNotEmpty && (pw.length < 8 || pw.length > 128)) {
              setState(() => _problem = 'Use 8 to 128 characters');
              return;
            }
            if (port == null || port < 1 || port > 65535) {
              setState(() => _problem = 'Enter a valid port');
              return;
            }
            Navigator.of(context).pop(
              _SetupChoice(
                pw,
                port,
                _model,
                widget.pcs.isEmpty
                    ? null
                    : _McpChoice(
                        all: _mcpAll,
                        pcs: _mcpAll ? const {} : {..._mcp},
                      ),
              ),
            );
          },
          child: const Text('Start'),
        ),
      ],
    );
  }
}

class _DshSetupChoice {
  const _DshSetupChoice({
    required this.port,
    required this.localOnly,
    required this.defaultModel,
    required this.mcp,
  });

  final int port;
  final bool localOnly;
  final String defaultModel;

  /// Null = no PCs to choose from: leave the access as it is.
  final _McpChoice? mcp;
}

/// Set up DSH: web UI port and reach, default model, AI access to Remote
/// PCs (all PCs by default).
class _DshSetupDialog extends StatefulWidget {
  const _DshSetupDialog({
    required this.machine,
    required this.models,
    required this.pcs,
    required this.allSupported,
  });

  final GpMachine machine;
  final GpMachineModels? models;

  /// Confirmed Remote PCs, for AI access through MCP.
  final List<GpMachine> pcs;
  final bool allSupported;

  @override
  State<_DshSetupDialog> createState() => _DshSetupDialogState();
}

class _DshSetupDialogState extends State<_DshSetupDialog> {
  late final _port = TextEditingController(
    text: '${widget.machine.dshPortOrDefault}',
  );
  late bool _lan = !widget.machine.dshLocalOnly;
  late String _model = () {
    final m = widget.models;
    if (m == null || m.items.isEmpty) return '';
    if (m.defaultModel.isNotEmpty) return m.defaultModel;
    if (m.suggested.isNotEmpty) return m.suggested;
    return m.items.first.id;
  }();

  /// All PCs by default only for a DSH that is not connected yet (first
  /// setup, or after Disconnect); otherwise the access it has, so "Set up
  /// again" never quietly gives back access that was taken away.
  late bool _mcpAll =
      widget.machine.dshMcpAllMachines ||
      (!widget.machine.dshConnected && widget.machine.dshMcpMachines.isEmpty);
  late final Set<String> _mcp = {...widget.machine.dshMcpMachines};
  String? _problem;

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = [...?widget.models?.items]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Set up DSH'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '1. Install DSH and its own Node (about 1.1 GB) when missing\n'
              '2. Connect it to GoProxy\n3. Set its default model\n'
              '4. Run its web UI',
            ),
            const SizedBox(height: 12),
            if (items.isNotEmpty)
              DropdownButtonFormField<String>(
                key: const Key('goproxy-dsh-model'),
                initialValue: _model.isEmpty ? null : _model,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Default model',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final x in items)
                    DropdownMenuItem(value: x.id, child: Text(x.name)),
                ],
                onChanged: (v) => setState(() => _model = v ?? _model),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('goproxy-dsh-port'),
              controller: _port,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Web UI port',
                border: OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              key: const Key('goproxy-dsh-lan'),
              contentPadding: EdgeInsets.zero,
              value: _lan,
              title: const Text('Reachable from the local network'),
              subtitle: _lan
                  ? Text(
                      'Not recommended: plain HTTP. Anyone on your network who '
                      'has the login link can run commands on '
                      '${widget.machine.name}.',
                      style: TextStyle(color: theme.colorScheme.error),
                    )
                  : const Text('codeview opens DSH through GoProxy.'),
              onChanged: (v) => setState(() => _lan = v),
            ),
            if (widget.pcs.isNotEmpty) ...[
              const SizedBox(height: 8),
              _McpAccessPicker(
                keyPrefix: 'goproxy-dsh-mcp',
                agent: 'DSH on ${widget.machine.name}',
                pcs: widget.pcs,
                all: _mcpAll,
                picked: _mcp,
                allSupported: widget.allSupported,
                onAll: (v) => setState(() => _mcpAll = v),
                onPick: (id, on) =>
                    setState(() => on ? _mcp.add(id) : _mcp.remove(id)),
              ),
            ],
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _problem!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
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
          key: const Key('goproxy-dsh-start'),
          onPressed: () {
            final port = int.tryParse(_port.text.trim());
            if (port == null || port < 1 || port > 65535) {
              setState(() => _problem = 'Enter a valid port');
              return;
            }
            Navigator.of(context).pop(
              _DshSetupChoice(
                port: port,
                localOnly: !_lan,
                defaultModel: _model,
                mcp: widget.pcs.isEmpty
                    ? null
                    : _McpChoice(
                        all: _mcpAll,
                        pcs: _mcpAll ? const {} : {..._mcp},
                      ),
              ),
            );
          },
          child: const Text('Start'),
        ),
      ],
    );
  }
}

// ---- Add PC ----------------------------------------------------------------------

/// The web UI's "Add PC" flow: details → host key → access → done. Pops
/// with the added PC (or null when nothing was added).
class AddPcPage extends StatefulWidget {
  const AddPcPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<AddPcPage> createState() => _AddPcPageState();
}

enum _AddStep { details, fingerprint, access, done }

class _AddPcPageState extends State<AddPcPage> {
  _AddStep _step = _AddStep.details;
  final _name = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '22');
  String? _portProblem;
  final _user = TextEditingController();
  final _sshPassword = TextEditingController();
  GpMachine? _machine;
  ({String publicKey, String command})? _key;
  bool _busy = false;
  String? _message;
  bool _online = false;

  GoProxyController get _gp => widget.controller;

  Future<void> _run(Future<void> Function() step) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await step();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addDetails() => _run(() async {
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) {
      setState(() => _portProblem = 'Enter a valid port');
      return;
    }
    final machine = await gpWeb(
      context,
      _gp,
      (web, _) => web.addMachine(
        name: _name.text.trim(),
        host: _host.text.trim(),
        port: port,
        user: _user.text.trim(),
      ),
      verb: 'Add PC',
    );
    if (machine == null || !mounted) return;
    setState(() {
      _machine = machine;
      _step = _AddStep.fingerprint;
    });
  });

  Future<void> _confirm() => _run(() async {
    final m = _machine!;
    final fp = m.pendingFingerprint.isNotEmpty
        ? m.pendingFingerprint
        : m.fingerprint;
    final confirmed = await gpWeb(
      context,
      _gp,
      (web, _) => web.confirmHostKey(m.id, fp),
    );
    if (confirmed == null || !mounted) return;
    setState(() => _step = _AddStep.access);
  });

  Future<void> _installKey() => _run(() async {
    final m = _machine!;
    final ok = await gpWeb(context, _gp, (web, _) async {
      await web.installKey(m.id, _sshPassword.text);
      return web.checkMachine(m.id);
    });
    _sshPassword.clear();
    if (ok == null || !mounted) return;
    setState(() {
      _online = ok.online;
      _message = ok.online
          ? 'Connected'
          : 'Saved, not connected yet: ${ok.error}';
      _step = _AddStep.done;
    });
  });

  Future<void> _loadKey() => _run(() async {
    final key = await gpCall(context, _gp.api.sshKey);
    if (key != null && mounted) setState(() => _key = key);
  });

  Future<void> _checkManual() => _run(() async {
    final m = _machine!;
    final status = await gpWeb(
      context,
      _gp,
      (web, _) => web.checkMachine(m.id),
    );
    if (status == null || !mounted) return;
    if (status.online) {
      setState(() {
        _online = true;
        _message = 'Connected';
        _step = _AddStep.done;
      });
    } else {
      setState(() => _message = 'Not reachable yet: ${status.error}');
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Add PC')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ...switch (_step) {
            _AddStep.details => _details(),
            _AddStep.fingerprint => _fingerprint(theme),
            _AddStep.access => _access(theme),
            _AddStep.done => _done(),
          },
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(),
            ),
          if (_message != null && _step != _AddStep.done)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!),
            ),
        ],
      ),
    );
  }

  List<Widget> _details() => [
    const Text(
      'A Linux or macOS computer on your local network with SSH. GoProxy reads '
      'its host key; you confirm it next.',
    ),
    const SizedBox(height: 12),
    TextField(
      key: const Key('goproxy-addpc-name'),
      controller: _name,
      decoration: const InputDecoration(
        labelText: 'Name',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      key: const Key('goproxy-addpc-host'),
      controller: _host,
      keyboardType: TextInputType.url,
      decoration: const InputDecoration(
        labelText: 'Address',
        hintText: '192.168.1.30',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            key: const Key('goproxy-addpc-port'),
            controller: _port,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() => _portProblem = null),
            decoration: InputDecoration(
              labelText: 'SSH port',
              errorText: _portProblem,
              errorMaxLines: 2,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: TextField(
            key: const Key('goproxy-addpc-user'),
            controller: _user,
            decoration: const InputDecoration(
              labelText: 'User',
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ],
    ),
    const SizedBox(height: 16),
    FilledButton(
      key: const Key('goproxy-addpc-next'),
      onPressed: _busy ? null : _addDetails,
      child: const Text('Next'),
    ),
  ];

  List<Widget> _fingerprint(ThemeData theme) {
    final m = _machine!;
    final fp = m.pendingFingerprint.isNotEmpty
        ? m.pendingFingerprint
        : m.fingerprint;
    return [
      const Text("Compare this with the PC's own key fingerprint:"),
      const SizedBox(height: 8),
      SelectableText(fp, style: const TextStyle(fontFamily: 'monospace')),
      const SizedBox(height: 8),
      Text(
        'On the PC: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub',
        style: theme.textTheme.labelSmall,
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(m),
            child: const Text('Later'),
          ),
          const Spacer(),
          FilledButton(
            key: const Key('goproxy-addpc-confirm'),
            onPressed: _busy ? null : _confirm,
            child: const Text('It matches'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _access(ThemeData theme) => [
    const Text('How should GoProxy log in to the PC?'),
    const SizedBox(height: 12),
    Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Use my SSH password once',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const Text(
              "GoProxy logs in once and installs its key. The password is "
              'not stored.',
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('goproxy-addpc-sshpw'),
              controller: _sshPassword,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'SSH password',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                key: const Key('goproxy-addpc-install'),
                onPressed: _busy ? null : _installKey,
                child: const Text('Install key'),
              ),
            ),
          ],
        ),
      ),
    ),
    Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "I'll add GoProxy's key myself",
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            if (_key == null)
              TextButton(
                onPressed: _busy ? null : _loadKey,
                child: const Text('Show the command'),
              )
            else ...[
              SelectableText(
                _key!.command.isNotEmpty ? _key!.command : _key!.publicKey,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
              ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(
                          text: _key!.command.isNotEmpty
                              ? _key!.command
                              : _key!.publicKey,
                        ),
                      );
                      gpSnack(context, 'Copied');
                    },
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copy'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _busy ? null : _checkManual,
                    child: const Text('Check now'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  ];

  List<Widget> _done() => [
    Icon(
      _online ? Icons.check_circle_rounded : Icons.info_outline_rounded,
      size: 48,
      color: _online ? _okColor() : Colors.amber.shade700,
    ),
    const SizedBox(height: 8),
    Center(child: Text(_message ?? 'Saved')),
    const SizedBox(height: 16),
    FilledButton(
      key: const Key('goproxy-addpc-done'),
      onPressed: () => Navigator.of(context).pop(_machine),
      child: const Text('Open PC'),
    ),
  ];
}
