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

const _providers = {
  'opencode': 'OpenCode Go',
  'commandcode': 'Command Code',
  'open-design': 'Open-Design',
};

/// Shows a secret with Copy (tokens, keys). [once] = GoProxy never shows it
/// again: only Done closes the dialog.
Future<void> showSecretOnce(
  BuildContext context, {
  required String title,
  required String secret,
  String note = 'Shown only once — copy it now.',
  bool once = true,
}) => showDialog<void>(
  context: context,
  barrierDismissible: !once,
  builder: (context) => PopScope(
    canPop: !once,
    child: AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              secret,
              key: const Key('goproxy-secret'),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 12),
            Text(note),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: secret));
            gpSnack(context, 'Copied');
          },
          icon: const Icon(Icons.copy_rounded),
          label: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    ),
  ),
);

/// GoProxy → More → Accounts: providers (groups, accounts) and API users.
class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key, required this.controller, this.onOpenUrl});

  final GoProxyController controller;

  /// Opens a link (Open-Design activation page) in codeview.
  final ValueChanged<String>? onOpenUrl;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Accounts'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Providers'),
            Tab(text: 'Users'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          ProvidersPane(controller: controller, onOpenUrl: onOpenUrl),
          UsersPane(controller: controller),
        ],
      ),
    ),
  );
}

// ---- providers -----------------------------------------------------------------

class ProvidersPane extends StatefulWidget {
  const ProvidersPane({super.key, required this.controller, this.onOpenUrl});

  final GoProxyController controller;
  final ValueChanged<String>? onOpenUrl;

  @override
  State<ProvidersPane> createState() => _ProvidersPaneState();
}

class _ProvidersPaneState extends State<ProvidersPane>
    with GpWhileShown, GpLivePage {
  final Map<String, String> _probe = {};

  GoProxyController get _gp => widget.controller;
  GoProxyClient get _api => _gp.api;

  @override
  GoProxyController get liveController => _gp;

  Future<void> _do(Future<void> Function() call, {String? done}) async {
    final ok = await gpCallDone(context, call);
    await _gp.refresh();
    if (ok && done != null && mounted) gpSnack(context, done);
  }

  Future<void> _moves = Future.value();

  /// One move after another: each starts from what the last one saved.
  Future<void> _move(String id, int delta) => _moves = _moves.then((_) async {
    final s = _gp.state;
    if (!mounted || s == null) return;
    final order = [for (final a in s.accountsInOrder) a.id];
    final i = order.indexOf(id), j = i + delta;
    if (i < 0 || j < 0 || j >= order.length) return;
    order
      ..removeAt(i)
      ..insert(j, id);
    await _do(() => _api.setAccountOrder(order));
  });

  Future<void> _edit(GpAccount? account) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AccountFormPage(api: _api, account: account),
      ),
    );
    if (saved == true) await _gp.refresh();
  }

  Future<void> _test(GpAccount a) async {
    gpSnack(context, 'Testing ${a.name}…');
    final r = await gpCall(context, () => _api.testAccount(a.id));
    if (r == null || !mounted) return;
    final usage = r['usage'] is Map ? r['usage'] as Map : const {};
    String pct(String k) {
      final w = usage[k];
      return w is Map && w['percent'] is num
          ? '${(w['percent'] as num).round()}%'
          : '—';
    }

    gpSnack(
      context,
      r['ok'] == true
          ? '${a.name} OK · 5h ${pct('rolling')} · weekly ${pct('weekly')} · '
                'monthly ${pct('monthly')}'
          : '${a.name}: ${r['error'] ?? 'failed'}',
    );
  }

  Future<void> _reveal(GpAccount a) async {
    final keys = await gpWeb(
      context,
      _gp,
      (web, password) => web.accountKeys(password: password),
      verb: 'Show',
    );
    if (keys == null || !mounted) return;
    await showSecretOnce(
      context,
      title: '${a.name} key',
      secret: keys[a.id] ?? '(no key)',
      note: 'Keep it secret.',
      once: false,
    );
  }

  Future<void> _delete(GpAccount a) async {
    if (!await gpConfirm(
      context,
      title: 'Delete ${a.name}',
      body: 'GoProxy forgets this account and its key.',
      ok: 'Delete',
      danger: true,
    )) {
      return;
    }
    await _do(() => _api.deleteAccount(a.id), done: 'Deleted');
  }

  Future<void> _amrProbe(GpAccount a) async {
    setState(() => _probe[a.id] = 'Probing…');
    final r = await gpCall(context, () => _api.amrProbe(a.id));
    if (!mounted) return;
    setState(() {
      _probe[a.id] = r == null
          ? 'Probe failed'
          : [
              'Concurrency ${r['concurrencyUsed'] ?? '?'}/${r['concurrencyLimit'] ?? '?'}',
              if (r['tier'] != null) 'tier ${r['tier']}',
              if (r['modelsTotal'] != null)
                'models ${r['modelsEnabled'] ?? '?'}/${r['modelsTotal']}',
              if (r['okCount'] != null) '${r['okCount']} ok',
              if (r['limitedCount'] != null) '${r['limitedCount']} limited',
              if (r['note'] is String && (r['note'] as String).isNotEmpty)
                r['note'],
            ].join(' · ');
    });
  }

  Future<void> _odLogin(GpAccount a) async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _OdLoginDialog(api: _api, account: a, onOpenUrl: widget.onOpenUrl),
    );
    await _gp.refresh();
  }

  Future<void> _vpn(GpAccount a, GpState s) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _VpnDialog(api: _api, account: a, state: s),
    );
    await _gp.refresh();
  }

  Future<void> _group(GpState s, GpGroup? group) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _GroupDialog(api: _api, state: s, group: group),
    );
    if (saved == true) await _gp.refresh();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _gp,
    builder: (context, _) {
      final s = _gp.state;
      if (s == null) {
        return GpWaiting(problem: _gp.error, onRetry: _gp.refresh);
      }
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final order = [for (final a in s.accountsInOrder) a.id];
      final accounts = [
        for (final id in order) ...s.accounts.where((a) => a.id == id),
      ];
      return Scaffold(
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('goproxy-add-account'),
          heroTag: 'goproxy-add-account',
          onPressed: () => _edit(null),
          icon: const Icon(Icons.add),
          label: const Text('Add account'),
        ),
        body: RefreshIndicator(
          onRefresh: _gp.refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            children: [
              GpSection(
                'Provider groups',
                trailing: TextButton.icon(
                  key: const Key('goproxy-new-group'),
                  onPressed: () => _group(s, null),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New group'),
                ),
              ),
              if (s.groups.isEmpty)
                Text(
                  'Groups pool accounts with their own failover order.',
                  style: theme.textTheme.bodySmall,
                ),
              for (final g in s.groups)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Row(
                      children: [
                        Expanded(child: Text(g.name)),
                        if (!g.enabled) gpChip('disabled', scheme.outline),
                        if (g.paused) gpChip('paused', Colors.amber.shade700),
                      ],
                    ),
                    subtitle: Text(
                      '${g.accounts.map(s.accountName).join(' → ')}\n'
                      '${g.models.isEmpty ? 'all models (unrestricted)' : g.models.join(', ')}',
                    ),
                    isThreeLine: true,
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) async {
                        switch (v) {
                          case 'edit':
                            await _group(s, g);
                          case 'toggle':
                            await _do(
                              () => _api.saveGroup(
                                id: g.id,
                                name: g.name,
                                accounts: g.accounts,
                                models: g.models,
                                enabled: !g.enabled,
                                paused: g.paused,
                              ),
                            );
                          case 'delete':
                            if (await gpConfirm(
                              context,
                              title: 'Delete ${g.name}',
                              body: 'Its accounts stay; only the group goes.',
                              ok: 'Delete',
                              danger: true,
                            )) {
                              await _do(() => _api.deleteGroup(g.id));
                            }
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(
                          value: 'toggle',
                          child: Text(g.enabled ? 'Disable' : 'Enable'),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete'),
                        ),
                      ],
                    ),
                  ),
                ),
              const GpSection('Accounts (priority order)'),
              for (final a in accounts)
                _accountRow(
                  context,
                  s,
                  a,
                  accounts.indexOf(a),
                  accounts.length,
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _accountRow(
    BuildContext context,
    GpState s,
    GpAccount a,
    int index,
    int count,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (status, statusColor) = gpAccountStatus(a, scheme);
    final group = s.groupOf(a.id);
    final vpn = s.vpn[a.id];
    final od = a.provider == 'open-design';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      gpChip(a.providerLabel, scheme.primary),
                      gpChip(status, statusColor),
                      if (s.preferred == a.id)
                        gpChip('used first', scheme.tertiary),
                      if (a.quotaAdvisory)
                        gpChip('control quota', scheme.outline),
                      if (group != null)
                        gpChip('in ${group.name}', scheme.outline),
                      if ((s.globalVpn || a.vpnEnabled) && vpn != null)
                        gpChip(vpn.label, scheme.secondary),
                    ],
                  ),
                  if (a.keyMasked.isNotEmpty)
                    Text(a.keyMasked, style: theme.textTheme.labelSmall),
                  if (a.tracked5h != null && a.control.isEmpty)
                    Text(
                      'Tracked 5 h: ${a.tracked5h!.requests} req · '
                      '${fmtCount(a.tracked5h!.tokens)} tokens',
                      style: theme.textTheme.labelSmall,
                    ),
                  if (_probe[a.id] != null)
                    Text(_probe[a.id]!, style: theme.textTheme.labelSmall),
                ],
              ),
            ),
            PopupMenuButton<String>(
              key: Key('goproxy-account-menu-${a.id}'),
              onSelected: (v) async {
                switch (v) {
                  case 'edit':
                    await _edit(a);
                  case 'test':
                    await _test(a);
                  case 'reveal':
                    await _reveal(a);
                  case 'up':
                    await _move(a.id, -1);
                  case 'down':
                    await _move(a.id, 1);
                  case 'pause':
                    await _do(
                      () => _api.updateAccount(a.id, enabled: !a.enabled),
                    );
                  case 'vpn':
                    await _vpn(a, s);
                  case 'probe':
                    await _amrProbe(a);
                  case 'odlogin':
                    await _odLogin(a);
                  case 'cooldown':
                    await _do(() => _api.clearCooldown(a.id));
                  case 'delete':
                    await _delete(a);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit')),
                const PopupMenuItem(value: 'test', child: Text('Test')),
                const PopupMenuItem(value: 'reveal', child: Text('Show key')),
                if (index > 0)
                  const PopupMenuItem(value: 'up', child: Text('Move up')),
                if (index < count - 1)
                  const PopupMenuItem(value: 'down', child: Text('Move down')),
                PopupMenuItem(
                  value: 'pause',
                  child: Text(a.enabled ? 'Pause' : 'Resume'),
                ),
                if (a.benched)
                  const PopupMenuItem(
                    value: 'cooldown',
                    child: Text('Clear cooldown'),
                  ),
                const PopupMenuItem(value: 'vpn', child: Text('VPN…')),
                if (od) ...[
                  const PopupMenuItem(
                    value: 'probe',
                    child: Text('Probe limits'),
                  ),
                  const PopupMenuItem(
                    value: 'odlogin',
                    child: Text('Sign in for usage…'),
                  ),
                ],
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Add / edit an account: provider, name, key (+ Open-Design control key).
class AccountFormPage extends StatefulWidget {
  const AccountFormPage({super.key, required this.api, this.account});

  final GoProxyClient api;
  final GpAccount? account;

  @override
  State<AccountFormPage> createState() => _AccountFormPageState();
}

class _AccountFormPageState extends State<AccountFormPage> {
  late String _provider = widget.account?.provider ?? 'opencode';
  late final _name = TextEditingController(text: widget.account?.name ?? '');
  final _key = TextEditingController();
  final _control = TextEditingController();
  bool _clearControl = false;
  bool _busy = false;
  String? _problem;

  bool get _editing => widget.account != null;

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _problem = 'Enter a name');
      return;
    }
    if (!_editing && _key.text.trim().isEmpty) {
      setState(() => _problem = 'Enter the API key');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      if (_editing) {
        await widget.api.updateAccount(
          widget.account!.id,
          name: name,
          provider: _provider,
          key: _key.text.trim(),
          controlKey: _control.text.trim(),
          clearControlKey: _clearControl ? true : null,
        );
      } else {
        await widget.api.addAccount(
          name: name,
          key: _key.text.trim(),
          provider: _provider,
          controlKey: _control.text.trim(),
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_editing ? 'Edit account' : 'Add account')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<String>(
          key: const Key('goproxy-account-provider'),
          initialValue: _provider,
          decoration: const InputDecoration(
            labelText: 'Provider',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final e in _providers.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => _provider = v ?? _provider),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('goproxy-account-name'),
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Name',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('goproxy-account-key'),
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'API key',
            helperText: _editing
                ? 'Leave empty to keep the stored key'
                : 'GoProxy checks it with the provider before saving',
            border: const OutlineInputBorder(),
          ),
        ),
        if (_provider == 'open-design') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _control,
            obscureText: true,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Control key (optional, vela_ctrl_…)',
              helperText: 'Lets GoProxy read the plan limits',
              border: OutlineInputBorder(),
            ),
          ),
          if (_editing)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _clearControl,
              onChanged: (v) => setState(() => _clearControl = v ?? false),
              title: const Text('Remove the stored control key'),
            ),
        ],
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _problem!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('goproxy-account-save'),
          onPressed: _busy ? null : _save,
          child: _busy ? const GpBusy() : const Text('Save'),
        ),
      ],
    ),
  );
}

class _GroupDialog extends StatefulWidget {
  const _GroupDialog({required this.api, required this.state, this.group});

  final GoProxyClient api;
  final GpState state;
  final GpGroup? group;

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late final List<String> _members = [...?widget.group?.accounts];
  late final Set<String> _models = {...?widget.group?.models};
  String? _problem;
  bool _busy = false;

  List<String> get _modelChoices {
    final catalog = widget.state.raw['commandCatalog'];
    return {
      ...widget.state.models,
      if (catalog is List)
        for (final c in catalog)
          if (c is Map && c['slug'] is String) 'commandcode/${c['slug']}',
    }.toList()..sort();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _members.isEmpty) {
      setState(() => _problem = 'Name it and pick at least one account');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.api.saveGroup(
        id: widget.group?.id,
        name: _name.text.trim(),
        accounts: _members,
        models: _models.toList(),
        enabled: widget.group?.enabled ?? true,
        paused: widget.group?.paused ?? false,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final others = s.accounts.where((a) => !_members.contains(a.id));
    return AlertDialog(
      title: Text(widget.group == null ? 'New group' : 'Edit group'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            TextField(
              key: const Key('goproxy-group-name'),
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Members (top first = failover order)',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            for (var i = 0; i < _members.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(s.accountName(_members[i])),
                leading: IconButton(
                  tooltip: 'Remove from the group',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() => _members.removeAt(i)),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Move up',
                      icon: const Icon(Icons.arrow_upward),
                      onPressed: i == 0
                          ? null
                          : () => setState(() {
                              final m = _members.removeAt(i);
                              _members.insert(i - 1, m);
                            }),
                    ),
                    IconButton(
                      tooltip: 'Move down',
                      icon: const Icon(Icons.arrow_downward),
                      onPressed: i == _members.length - 1
                          ? null
                          : () => setState(() {
                              final m = _members.removeAt(i);
                              _members.insert(i + 1, m);
                            }),
                    ),
                  ],
                ),
              ),
            for (final a in others)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add_circle_outline),
                title: Text('${a.name} [${a.providerLabel}]'),
                onTap: () => setState(() => _members.add(a.id)),
              ),
            const Divider(),
            Text(
              _models.isEmpty
                  ? 'Models: all (unrestricted)'
                  : 'Models: ${_models.length} chosen',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            for (final m in _modelChoices)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _models.contains(m),
                title: Text(m),
                onChanged: (v) => setState(
                  () => v == true ? _models.add(m) : _models.remove(m),
                ),
              ),
            if (_problem != null)
              Text(
                _problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('goproxy-group-save'),
          onPressed: _busy ? null : _save,
          child: _busy ? const GpBusy() : const Text('Save'),
        ),
      ],
    );
  }
}

class _VpnDialog extends StatefulWidget {
  const _VpnDialog({
    required this.api,
    required this.account,
    required this.state,
  });

  final GoProxyClient api;
  final GpAccount account;
  final GpState state;

  @override
  State<_VpnDialog> createState() => _VpnDialogState();
}

class _VpnDialogState extends State<_VpnDialog> {
  late bool _enabled = widget.account.vpnEnabled;
  final _ovpn = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  String? _problem;
  bool _busy = false;

  Future<void> _save() async {
    final ovpn = _ovpn.text.trim();
    if (ovpn.isNotEmpty && !ovpn.contains('remote ')) {
      setState(() => _problem = 'That is not an .ovpn profile (no "remote")');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.api.updateAccount(
        widget.account.id,
        vpn: {
          'enabled': _enabled,
          if (ovpn.isNotEmpty) 'ovpn': ovpn,
          if (_user.text.trim().isNotEmpty) 'authUser': _user.text.trim(),
          if (_pass.text.isNotEmpty) 'authPass': _pass.text,
        },
      );
      if (mounted) Navigator.of(context).pop();
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.state.vpn[widget.account.id];
    if (widget.state.globalVpn) {
      return AlertDialog(
        title: const Text('VPN'),
        content: Text(
          'Managed globally (Settings → Global VPN).'
          '${status == null ? '' : '\n${status.label}'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    }
    return AlertDialog(
      title: Text('VPN for ${widget.account.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status != null) Text(status.label),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Send this account through a VPN'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            TextField(
              controller: _ovpn,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: '.ovpn profile (paste; empty keeps the stored one)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _user,
              decoration: const InputDecoration(labelText: 'Auth user'),
            ),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Auth password (empty keeps it)',
              ),
            ),
            if (_problem != null)
              Text(
                _problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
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
          onPressed: _busy ? null : _save,
          child: _busy ? const GpBusy() : const Text('Save'),
        ),
      ],
    );
  }
}

class _OdLoginDialog extends StatefulWidget {
  const _OdLoginDialog({
    required this.api,
    required this.account,
    this.onOpenUrl,
  });

  final GoProxyClient api;
  final GpAccount account;
  final ValueChanged<String>? onOpenUrl;

  @override
  State<_OdLoginDialog> createState() => _OdLoginDialogState();
}

class _OdLoginDialogState extends State<_OdLoginDialog> {
  Map<String, Object?>? _flow;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final flow = await widget.api.odLogin(widget.account.id);
      if (!mounted) return;
      setState(() {
        _flow = flow;
        _error = null;
      });
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _check());
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _check() async {
    try {
      final flow = await widget.api.odLoginStatus(widget.account.id);
      if (!mounted) return;
      setState(() => _flow = flow);
      if (flow['state'] != 'pending') _poll?.cancel();
    } on GoProxyException catch (e) {
      // A later check usually works. But a GoProxy that was restarted no
      // longer knows this sign-in.
      if (e.status != 404 || !mounted) return;
      _poll?.cancel();
      setState(
        () => _flow = {
          'state': 'error',
          'message': 'GoProxy was restarted. Start the sign-in again.',
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final flow = _flow;
    final state = '${flow?['state'] ?? ''}';
    final url = '${flow?['activationUrl'] ?? ''}';
    return AlertDialog(
      title: const Text('Sign in for usage'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null) Text(_error!),
          if (flow == null && _error == null)
            const Center(child: CircularProgressIndicator()),
          if (state == 'pending') ...[
            const Text('Open the page and enter this code:'),
            const SizedBox(height: 8),
            SelectableText(
              '${flow?['userCode'] ?? ''}',
              style: const TextStyle(fontSize: 24, fontFamily: 'monospace'),
            ),
            if (url.startsWith('https://'))
              Wrap(
                children: [
                  TextButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: url));
                      gpSnack(context, 'Link copied');
                    },
                    child: const Text('Copy link'),
                  ),
                  if (widget.onOpenUrl != null)
                    TextButton(
                      onPressed: () => widget.onOpenUrl!(url),
                      child: const Text('Open page'),
                    ),
                ],
              ),
            const LinearProgressIndicator(),
          ],
          if (state == 'approved')
            Text('Signed in · control key ${flow?['controlKeyMasked'] ?? ''}'),
          if (state == 'denied' ||
              state == 'expired' ||
              state == 'canceled' ||
              state == 'error')
            Text(
              'Sign-in $state${flow?['message'] == null ? '' : ': ${flow!['message']}'}',
            ),
        ],
      ),
      actions: [
        if (state == 'error' || state == 'expired' || state == 'denied')
          TextButton(onPressed: _start, child: const Text('Try again')),
        if (state == 'pending')
          TextButton(
            onPressed: () async {
              _poll?.cancel();
              await gpCall(
                context,
                () => widget.api.odLoginCancel(widget.account.id),
              );
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Cancel sign-in'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

// ---- users ------------------------------------------------------------------------

class UsersPane extends StatefulWidget {
  const UsersPane({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<UsersPane> createState() => _UsersPaneState();
}

class _UsersPaneState extends State<UsersPane> {
  List<GpUser>? _users;
  String? _error;

  GoProxyController get _gp => widget.controller;
  GoProxyClient get _api => _gp.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_users == null && _error != null) setState(() => _error = null);
    try {
      final users = await _api.users();
      if (mounted) {
        setState(() {
          _users = users;
          _error = null;
        });
      }
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _do(Future<void> Function() call) async {
    await gpCall(context, call);
    await _load();
  }

  Future<void> _add() async {
    final name = await gpPrompt(context, title: 'New API user', label: 'Name');
    if (name == null || name.trim().isEmpty || !mounted) return;
    final budget = await gpPromptAmount(
      context,
      title: 'Monthly budget',
      label: 'USD per month (0 = no limit)',
      initial: '0',
    );
    if (budget == null || !mounted) return;
    final token = await gpCall(
      context,
      () => _api.createUser(name: name.trim(), monthlyBudget: budget),
    );
    await _load();
    if (token != null && token.isNotEmpty && mounted) {
      await showSecretOnce(
        context,
        title: 'Token for ${name.trim()}',
        secret: token,
        note:
            'Shown only once. Clients send it as "Authorization: Bearer" to '
            'the proxy.',
      );
    }
  }

  Future<void> _menu(GpUser u, String action) async {
    switch (action) {
      case 'toggle':
        await _do(() => _api.updateUser(u.id, {'enabled': !u.enabled}));
      case 'budget':
        final v = await gpPromptAmount(
          context,
          title: 'Monthly budget',
          label: 'USD per month (0 = no limit)',
          initial: u.monthlyBudget == 0 ? '0' : '${u.monthlyBudget}',
        );
        if (v != null) {
          await _do(() => _api.updateUser(u.id, {'monthlyBudget': v}));
        }
      case 'limits':
        final rpm = await gpPromptCount(
          context,
          title: 'Requests per minute',
          label: 'rpm (0 = no limit)',
          initial: '${u.rpm}',
        );
        if (rpm == null || !mounted) return;
        final tpm = await gpPromptCount(
          context,
          title: 'Tokens per minute',
          label: 'tpm (0 = no limit)',
          initial: '${u.tpm}',
        );
        if (tpm == null) return;
        await _do(() => _api.updateUser(u.id, {'rpm': rpm, 'tpm': tpm}));
      case 'models':
        List<String> split(String v) =>
            v.split(RegExp(r'[\s,]+')).where((x) => x.isNotEmpty).toList();
        final allowed = await gpPrompt(
          context,
          title: 'Allowed models',
          label: 'Comma separated (empty = all)',
          initial: u.allowedModels.join(', '),
        );
        if (allowed == null || !mounted) return;
        final denied = await gpPrompt(
          context,
          title: 'Denied models',
          label: 'Comma separated (wins over allowed)',
          initial: u.deniedModels.join(', '),
        );
        if (denied == null) return;
        await _do(
          () => _api.updateUser(u.id, {
            'allowedModels': split(allowed),
            'deniedModels': split(denied),
          }),
        );
      case 'token':
        if (!await gpConfirm(
          context,
          title: 'New token for ${u.name}',
          body: 'The old token stops working at once.',
          ok: 'Regenerate',
        )) {
          return;
        }
        if (!mounted) return;
        final token = await gpCall(
          context,
          () => _api.regenerateUserToken(u.id),
        );
        if (token != null && token.isNotEmpty && mounted) {
          await showSecretOnce(
            context,
            title: 'Token for ${u.name}',
            secret: token,
          );
        }
      case 'revoke':
        if (!await gpConfirm(
          context,
          title: 'Revoke opencode sign-ins',
          body: 'Every opencode signed in as ${u.name} signs out.',
          ok: 'Revoke',
          danger: true,
        )) {
          return;
        }
        if (!mounted) return;
        await gpWeb(context, _gp, (web, _) => web.consoleRevoke(u.id));
        await _load();
      case 'delete':
        if (!await gpConfirm(
          context,
          title: 'Delete ${u.name}',
          body: 'Its token stops working.',
          ok: 'Delete',
          danger: true,
        )) {
          return;
        }
        await _do(() => _api.deleteUser(u.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final users = _users;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('goproxy-add-user'),
        heroTag: 'goproxy-add-user',
        onPressed: _add,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add user'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
          children: [
            if (users == null)
              GpWaiting(problem: _error, onRetry: _load)
            else if (_error != null)
              GpBanner(_error!, color: scheme.error, icon: Icons.cloud_off),
            if (users != null && users.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'No API users. Give one to another person or device: its '
                  'usage is counted separately.',
                ),
              ),
            for (final u in users ?? const <GpUser>[])
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Row(
                    children: [
                      Expanded(child: Text(u.name)),
                      if (!u.enabled) gpChip('disabled', scheme.outline),
                    ],
                  ),
                  subtitle: Text(
                    [
                      u.lastSeen == null
                          ? 'never used'
                          : 'last seen ${fmtAgo(u.lastSeen!)}',
                      if (u.monthlyBudget > 0)
                        'budget ${fmtUsd(u.monthlyBudget)}/mo',
                      if (u.rpm > 0 || u.tpm > 0) 'rpm ${u.rpm} · tpm ${u.tpm}',
                      if (u.allowedModels.isNotEmpty)
                        'only: ${u.allowedModels.join(', ')}',
                      if (u.deniedModels.isNotEmpty)
                        'deny: ${u.deniedModels.join(', ')}',
                      if (u.consoleSignins > 0)
                        'opencode sign-ins: ${u.consoleSignins}',
                    ].join(' · '),
                  ),
                  trailing: PopupMenuButton<String>(
                    key: Key('goproxy-user-menu-${u.id}'),
                    onSelected: (v) => _menu(u, v),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'toggle',
                        child: Text(u.enabled ? 'Disable' : 'Enable'),
                      ),
                      const PopupMenuItem(
                        value: 'budget',
                        child: Text('Budget…'),
                      ),
                      const PopupMenuItem(
                        value: 'limits',
                        child: Text('Limits…'),
                      ),
                      const PopupMenuItem(
                        value: 'models',
                        child: Text('Model access…'),
                      ),
                      const PopupMenuItem(
                        value: 'token',
                        child: Text('Regenerate token'),
                      ),
                      if (u.consoleSignins > 0)
                        const PopupMenuItem(
                          value: 'revoke',
                          child: Text('Revoke opencode sign-ins'),
                        ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
