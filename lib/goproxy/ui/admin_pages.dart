import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/accounts_page.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

// ---- opencode sign-ins ----------------------------------------------------------

/// Approve or deny opencode device sign-ins (web login).
class SigninsPage extends StatefulWidget {
  const SigninsPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<SigninsPage> createState() => _SigninsPageState();
}

class _SigninsPageState extends State<SigninsPage>
    with GpPageLoad<SigninsPage> {
  GpSignins? _data;

  /// userCode → chosen user id ('' = a new user).
  final Map<String, String> _choice = {};

  GoProxyController get _gp => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() => loadPage(
    () => gpAskWeb(context, _gp, (w, _) => w.signins(), verb: 'Show'),
    (data) => _data = data,
    empty: _data == null,
  );

  String _newName(GpPendingSignin p) => 'opencode on ${p.ip}';

  Future<void> _approve(GpPendingSignin p) async {
    final data = _data!;
    final pick =
        _choice[p.userCode] ??
        (data.users.any((u) => u.name == _newName(p))
            ? data.users.firstWhere((u) => u.name == _newName(p)).id
            : '');
    final done = await gpWebDone(
      context,
      _gp,
      (w, _) => pick.isEmpty
          ? w.approveSignin(p.userCode, newUserName: _newName(p))
          : w.approveSignin(p.userCode, userId: pick),
    );
    if (!done || !mounted) return;
    gpSnack(context, 'Approved ${p.userCode}');
    await _load();
  }

  Future<void> _deny(GpPendingSignin p) async {
    await gpWeb(context, _gp, (w, _) => w.denySignin(p.userCode));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('opencode sign-ins'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: data == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (data.pending.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No sign-in is waiting. Codes expire after 10 minutes.',
                    ),
                  ),
                if (data.users.isEmpty && !(_gp.state?.proxyTokenSet ?? false))
                  const GpBanner(
                    'Approving creates the first API user; from then on every '
                    'client must send a key.',
                    color: Colors.amber,
                    icon: Icons.info_outline,
                  ),
                for (final p in data.pending)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.userCode,
                            style: const TextStyle(
                              fontSize: 22,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${p.ip} · ${p.userAgent}'
                            '${p.created == null ? '' : ' · waiting ${fmtAgo(p.created!)}'}',
                            style: theme.textTheme.labelSmall,
                          ),
                          DropdownButtonFormField<String>(
                            initialValue:
                                _choice[p.userCode] ??
                                (data.users.any((u) => u.name == _newName(p))
                                    ? data.users
                                          .firstWhere(
                                            (u) => u.name == _newName(p),
                                          )
                                          .id
                                    : ''),
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Use this for',
                            ),
                            items: [
                              if (!data.users.any((u) => u.name == _newName(p)))
                                DropdownMenuItem(
                                  value: '',
                                  child: Text('New user: ${_newName(p)}'),
                                ),
                              for (final u in data.users)
                                DropdownMenuItem(
                                  value: u.id,
                                  child: Text(u.name),
                                ),
                            ],
                            onChanged: (v) =>
                                setState(() => _choice[p.userCode] = v ?? ''),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                key: Key('goproxy-deny-${p.userCode}'),
                                onPressed: () => _deny(p),
                                child: const Text('Deny'),
                              ),
                              FilledButton(
                                key: Key('goproxy-approve-${p.userCode}'),
                                onPressed: () => _approve(p),
                                child: const Text('Approve'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

// ---- MCP ---------------------------------------------------------------------------

/// AI access to Remote PCs (MCP): switch, keys and their PCs (web login;
/// turning on and new keys need the admin password re-check).
class McpPage extends StatefulWidget {
  const McpPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<McpPage> createState() => _McpPageState();
}

class _McpPageState extends State<McpPage> with GpPageLoad<McpPage> {
  GpMcp? _mcp;
  List<GpMachine> _pcs = const [];

  GoProxyController get _gp => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    await loadPage(
      () => gpAskWeb(context, _gp, (w, _) => w.mcp(), verb: 'Show'),
      (mcp) => _mcp = mcp,
      empty: _mcp == null,
    );
    if (!mounted || _mcp == null) return;
    final pcs = await gpCall(context, _gp.api.machines);
    if (pcs != null && mounted) setState(() => _pcs = pcs);
  }

  String _pcName(String id) =>
      _pcs.where((m) => m.id == id).firstOrNull?.name ?? id;

  Future<void> _toggle(bool on) async {
    if (!on &&
        (_mcp?.keys.isNotEmpty ?? false) &&
        !await gpConfirm(
          context,
          title: 'Turn MCP off',
          body: 'Running calls end and temporary SSH logins are taken back.',
          ok: 'Turn off',
          danger: true,
        )) {
      return;
    }
    if (!mounted) return;
    final mcp = await gpWeb(
      context,
      _gp,
      (w, password) => w.setMcp(enabled: on, password: password),
      verb: on ? 'Turn on' : 'Turn off',
    );
    if (mcp != null && mounted) setState(() => _mcp = mcp);
  }

  Future<void> _key(GpMcpKey? key) async {
    final result = await showDialog<_McpKeyChoice>(
      context: context,
      builder: (_) => _McpKeyDialog(pcs: _pcs, mcpKey: key),
    );
    if (result == null || !mounted) return;
    if (key == null) {
      final secret = await gpWeb(
        context,
        _gp,
        (w, password) => w.createMcpKey(
          name: result.name,
          machines: result.pcs,
          allMachines: result.all,
          password: password,
        ),
        verb: 'Create key',
      );
      if (secret != null && secret.isNotEmpty && mounted) {
        final url = _mcp?.url ?? '';
        await showSecretOnce(
          context,
          title: 'MCP key "${result.name}"',
          secret: secret,
          note:
              'Shown only once. Set it as GOPROXY_MCP_KEY where the client '
              'runs:\n\nexport GOPROXY_MCP_KEY=<key>\n\n'
              'opencode (opencode.json):\n{"mcp":{"servers":{"goproxy-pcs":'
              '{"type":"remote","url":"$url","headers":{"Authorization":'
              '"Bearer {env:GOPROXY_MCP_KEY}"},"timeout":{"execution":620000}}}}}\n\n'
              'Claude Code:\nclaude mcp add --transport http goproxy-pcs $url '
              '--header "Authorization: Bearer \$GOPROXY_MCP_KEY"\n\n'
              'Codex (~/.codex/config.toml):\n[mcp_servers.goproxy-pcs]\n'
              'url = "$url"\nbearer_token_env_var = "GOPROXY_MCP_KEY"\n'
              'tool_timeout_sec = 620',
        );
      }
    } else {
      final samePcs =
          result.all == key.allMachines &&
          setEquals(result.pcs.toSet(), key.machines.toSet());
      final added =
          !key.allMachines &&
          (result.all || result.pcs.any((p) => !key.machines.contains(p)));
      await gpWeb(
        context,
        _gp,
        (w, password) => w.updateMcpKey(
          key.id,
          name: result.name,
          machines: samePcs ? null : result.pcs,
          allMachines: samePcs ? null : result.all,
          password: added ? password : null,
        ),
        verb: 'Save',
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final mcp = _mcp;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('AI access to Remote PCs')),
      floatingActionButton: mcp == null || _pcs.isEmpty
          ? null
          : FloatingActionButton.extended(
              key: const Key('goproxy-mcp-new-key'),
              onPressed: () => _key(null),
              icon: const Icon(Icons.key_rounded),
              label: const Text('New key'),
            ),
      body: mcp == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                const GpBanner(
                  'AI clients with a key can run commands on its PCs and get '
                  'short SSH logins. Give each client its own key and only the '
                  'PCs it needs.',
                  color: Colors.amber,
                  icon: Icons.warning_amber_rounded,
                ),
                SwitchListTile(
                  key: const Key('goproxy-mcp-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('MCP server'),
                  subtitle: Text(mcp.enabled ? 'On' : 'Off'),
                  value: mcp.enabled,
                  onChanged: _toggle,
                ),
                if (mcp.url.isNotEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Address for clients'),
                    subtitle: SelectableText(mcp.url),
                    trailing: IconButton(
                      icon: const Icon(Icons.copy_rounded),
                      tooltip: 'Copy the address',
                      onPressed: () => gpCopy(context, mcp.url),
                    ),
                  ),
                const GpSection('Keys'),
                if (mcp.keys.isEmpty)
                  Text(
                    _pcs.isEmpty ? 'Add a Remote PC first.' : 'No keys yet.',
                    style: theme.textTheme.bodySmall,
                  ),
                for (final k in mcp.keys)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Row(
                        children: [
                          Expanded(child: Text(k.name)),
                          if (k.active)
                            gpChip('running now', Colors.green.shade600),
                        ],
                      ),
                      subtitle: Text(
                        '${k.allMachines ? 'All PCs, also ones added later' : k.machines.map(_pcName).join(', ')}\n'
                        '${k.lastUsed == null ? 'never used' : 'last used ${fmtAgo(k.lastUsed!)}'}',
                      ),
                      isThreeLine: true,
                      onTap: () => _key(k),
                      trailing: IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (!await gpConfirm(
                            context,
                            title: 'Delete ${k.name}',
                            body:
                                'Its calls end and its SSH logins are '
                                'taken back.',
                            ok: 'Delete',
                            danger: true,
                          )) {
                            return;
                          }
                          if (!context.mounted) return;
                          await gpWeb(
                            context,
                            _gp,
                            (w, _) => w.deleteMcpKey(k.id),
                          );
                          await _load();
                        },
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

typedef _McpKeyChoice = ({String name, bool all, List<String> pcs});

class _McpKeyDialog extends StatefulWidget {
  const _McpKeyDialog({required this.pcs, this.mcpKey});

  final List<GpMachine> pcs;
  final GpMcpKey? mcpKey;

  @override
  State<_McpKeyDialog> createState() => _McpKeyDialogState();
}

class _McpKeyDialogState extends State<_McpKeyDialog> {
  late final _name = TextEditingController(text: widget.mcpKey?.name ?? '');
  late final Set<String> _pcs = {...?widget.mcpKey?.machines};
  late bool _all = widget.mcpKey?.allMachines ?? false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.mcpKey == null ? 'New MCP key' : 'Edit key'),
    content: SizedBox(
      width: 400,
      child: ListView(
        shrinkWrap: true,
        children: [
          TextField(
            key: const Key('goproxy-mcp-key-name'),
            controller: _name,
            onChanged: (_) => setState(() {}), // Save needs a name
            decoration: const InputDecoration(
              labelText: 'Name (the client, e.g. "laptop claude")',
            ),
          ),
          const SizedBox(height: 8),
          const Text('PCs it may use'),
          CheckboxListTile(
            key: const Key('goproxy-mcp-pc-all'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _all,
            title: const Text('All PCs, also ones added later'),
            onChanged: (v) => setState(() => _all = v ?? false),
          ),
          for (final m in widget.pcs)
            CheckboxListTile(
              key: Key('goproxy-mcp-pc-${m.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _all || _pcs.contains(m.id),
              title: Text(m.name),
              subtitle: Text(m.host),
              onChanged: _all
                  ? null
                  : (v) => setState(
                      () => v == true ? _pcs.add(m.id) : _pcs.remove(m.id),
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
        key: const Key('goproxy-mcp-key-save'),
        onPressed: _name.text.trim().isEmpty || (!_all && _pcs.isEmpty)
            ? null
            : () => Navigator.of(context).pop((
                name: _name.text.trim(),
                all: _all,
                pcs: _all ? const <String>[] : _pcs.toList(),
              )),
        child: const Text('Save'),
      ),
    ],
  );
}

// ---- daemon log --------------------------------------------------------------------

class LogsPage extends StatefulWidget {
  const LogsPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> with GpPageLoad<LogsPage> {
  List<String>? _lines;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() => loadPage(
    () => gpAskWeb(
      context,
      widget.controller,
      (w, _) => w.logs(),
      verb: 'Show log',
    ),
    (lines) => _lines = lines,
    empty: _lines == null,
  );

  @override
  Widget build(BuildContext context) {
    final f = _filter.toLowerCase();
    final lines = [
      for (final l in (_lines ?? const <String>[]).reversed)
        if (f.isEmpty || l.toLowerCase().contains(f)) l,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Daemon log'),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy_rounded),
            onPressed: _lines == null
                ? null
                : () => gpCopy(context, _lines!.join('\n')),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: _lines == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Filter',
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _filter = v.trim()),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: lines.length,
                    itemBuilder: (context, i) => SelectableText(
                      lines[i],
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color:
                            lines[i].contains('ERROR') ||
                                lines[i].contains('level=error')
                            ? Theme.of(context).colorScheme.error
                            : lines[i].contains('WARN') ||
                                  lines[i].contains('level=warn')
                            ? gpTextColor(context, Colors.amber.shade800)
                            : null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

// ---- device tokens -------------------------------------------------------------------

/// API tokens (phone apps): list, create (shown once), revoke.
class DeviceTokensSection extends StatefulWidget {
  const DeviceTokensSection({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<DeviceTokensSection> createState() => _DeviceTokensSectionState();
}

class _DeviceTokensSectionState extends State<DeviceTokensSection>
    with GpPageLoad<DeviceTokensSection> {
  List<GpDeviceTokenInfo>? _tokens;

  GoProxyClient get _api => widget.controller.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => loadPage(
    _api.deviceTokens,
    (tokens) => _tokens = tokens,
    empty: _tokens == null,
  );

  @override
  Widget build(BuildContext context) {
    final mine = widget.controller.connection.deviceTokenId;
    final tokens = _tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tokens == null) GpWaiting(problem: loadProblem, onRetry: _load),
        for (final t in tokens ?? const <GpDeviceTokenInfo>[])
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${t.name}${t.id == mine ? ' (this codeview)' : ''}'),
            subtitle: Text(
              '${t.prefix}… · '
              '${t.lastUsedAt == null ? 'never used' : 'used ${fmtAgo(t.lastUsedAt!)}'}',
            ),
            trailing: t.id == mine
                ? null
                : IconButton(
                    tooltip: 'Revoke',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      if (!await gpConfirm(
                        context,
                        title: 'Revoke ${t.name}',
                        body: 'That device loses access at once.',
                        ok: 'Revoke',
                        danger: true,
                      )) {
                        return;
                      }
                      if (!context.mounted) return;
                      await gpCall(context, () => _api.revokeDeviceToken(t.id));
                      await _load();
                    },
                  ),
          ),
        TextButton.icon(
          key: const Key('goproxy-new-token'),
          onPressed: () async {
            final name = await gpPrompt(
              context,
              title: 'New API token',
              label: 'Device name',
            );
            if (name == null || name.trim().isEmpty || !context.mounted) return;
            final t = await gpCall(
              context,
              () => _api.createDeviceToken(name.trim()),
            );
            await _load();
            if (t != null && context.mounted) {
              await showSecretOnce(
                context,
                title: 'Token for ${name.trim()}',
                secret: t.token,
                note:
                    'Shown only once. It can do almost everything the admin '
                    'login can — keep it secret.',
              );
            }
          },
          icon: const Icon(Icons.add),
          label: const Text('Create token'),
        ),
      ],
    );
  }
}
