import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_ai.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connect.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';

typedef GoProxyConnectFn =
    Future<GoProxyConnectResult> Function({
      required String address,
      required String username,
      required String password,
      required String deviceName,
    });

typedef GoProxyLoginFn =
    Future<GoProxyLogin> Function(
      String adminUrl,
      String username,
      String password,
    );

/// Imports GoProxy's Remote PCs into codeview's servers (HomeScreen owns
/// the list). [session] is a WEB session client.
typedef GoProxyImportFn =
    Future<PcImportPlan> Function(GoProxyClient session, String? adminPassword);

Future<GoProxyLogin> _defaultLogin(String adminUrl, String user, String pw) =>
    GoProxyClient(adminUrl: adminUrl).login(user, pw);

/// Settings > GoProxy: connect once (admin password used and forgotten),
/// import the Remote PCs' opencode web UIs, wire AI editing, disconnect.
class GoProxySettingsTab extends StatefulWidget {
  const GoProxySettingsTab({
    super.key,
    required this.controller,
    this.connect = connectGoProxy,
    this.login = _defaultLogin,
    this.onImportPcs,
    this.configureAi,
    this.onOpenWebUi,
    this.onAiConfigured,
  });

  /// After AI editing was switched to GoProxy (the screen holding the AI
  /// Editing fields must re-read them, or it keeps the old key).
  final VoidCallback? onAiConfigured;

  final GoProxyController controller;
  final GoProxyConnectFn connect;
  final GoProxyLoginFn login;

  /// Null hides the import (Settings opened without the server list).
  final GoProxyImportFn? onImportPcs;

  /// Defaults to [configureAiEditingFromGoProxy] with the controller's store.
  final Future<String> Function(GoProxyConnection connection)? configureAi;

  /// Opens GoProxy's own web UI as a codeview tab (Remote-PC actions,
  /// terminal, MCP keys need its web login).
  final ValueChanged<String>? onOpenWebUi;

  @override
  State<GoProxySettingsTab> createState() => _GoProxySettingsTabState();
}

class _GoProxySettingsTabState extends State<GoProxySettingsTab> {
  final _address = TextEditingController();
  final _username = TextEditingController(text: 'admin');
  final _password = TextEditingController();
  bool _importPcs = true;
  bool _useForAi = true;
  bool _busy = false;
  bool _showPassword = false;

  /// Result lines of the last action (✓ / ✗).
  final List<(bool, String)> _log = [];

  GoProxyController get _gp => widget.controller;

  @override
  void initState() {
    super.initState();
    _gp.addListener(_changed);
    // After the first frame: refresh() notifies listeners right away.
    if (_gp.isConfigured) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _gp.refresh());
    }
  }

  @override
  void dispose() {
    _gp.removeListener(_changed);
    _address.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _log.clear();
    });
    try {
      await action();
    } on GoProxyException catch (e) {
      _log.add((false, e.message));
    } catch (e) {
      _log.add((false, '$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _configureAi(GoProxyConnection connection) =>
      widget.configureAi?.call(connection) ??
      configureAiEditingFromGoProxy(connection: connection, store: _gp.store);

  Future<void> _connect() => _run(() async {
    final password = _password.text;
    final result = await widget.connect(
      address: _address.text.trim(),
      username: _username.text.trim(),
      password: password,
      deviceName:
          'codeview (${DateTime.now().toIso8601String().substring(0, 10)})',
    );
    _password.clear();
    await _gp.setConnection(result.connection);
    _log.add((true, 'Connected — codeview has its own device token'));
    if (_importPcs && widget.onImportPcs != null) {
      await _importWith(
        GoProxyClient(
          adminUrl: result.connection.adminUrl,
          token: result.sessionToken,
        ),
        password,
      );
    }
    if (_useForAi) await _setupAi(result.connection);
    await _gp.refresh();
  });

  Future<void> _importWith(GoProxyClient session, String? password) async {
    try {
      final plan = await widget.onImportPcs!(session, password);
      _log.add((true, 'Remote PCs: ${plan.summary}'));
    } on GoProxyException catch (e) {
      _log.add((false, 'Remote PCs: ${e.message}'));
    }
  }

  Future<void> _setupAi(GoProxyConnection connection) async {
    try {
      final model = await _configureAi(connection);
      _log.add((true, 'AI editing now uses GoProxy ($model)'));
      widget.onAiConfigured?.call();
    } on GoProxyException catch (e) {
      _log.add((false, 'AI editing: ${e.message}'));
    }
  }

  Future<void> _reimport() async {
    final password = await _askAdminPassword();
    if (password == null || !mounted) return;
    await _run(() async {
      final c = _gp.connection;
      final login = await widget.login(c.adminUrl, c.username, password);
      await _importWith(
        GoProxyClient(adminUrl: c.adminUrl, token: login.token),
        password,
      );
    });
  }

  Future<String?> _askAdminPassword() =>
      askGoProxyAdminPassword(context, username: _gp.connection.username);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        if (_gp.isConfigured) ..._connected(theme) else ..._form(theme),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: LinearProgressIndicator(),
          ),
        for (final (ok, text) in _log)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                  size: 18,
                  color: ok ? Colors.green.shade600 : theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(text)),
              ],
            ),
          ),
      ],
    );
  }

  List<Widget> _form(ThemeData theme) => [
    Text(
      'Connect codeview to your GoProxy: accounts, limits, statistics and '
      'sessions in the drawer, your Remote PCs\' opencode added '
      'automatically, and AI editing through your own accounts.',
      style: theme.textTheme.bodyMedium,
    ),
    const SizedBox(height: 16),
    TextField(
      key: const Key('goproxy-address'),
      controller: _address,
      keyboardType: TextInputType.url,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'GoProxy address',
        hintText: '192.168.1.20',
        helperText: 'The PC running GoProxy (admin port 4881)',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      key: const Key('goproxy-username'),
      controller: _username,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'Admin user',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      key: const Key('goproxy-password'),
      controller: _password,
      obscureText: !_showPassword,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: 'Admin password',
        helperText: 'Used once to create codeview\'s own token — never stored',
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
          onPressed: () => setState(() => _showPassword = !_showPassword),
        ),
      ),
      onSubmitted: (_) => _busy ? null : _connect(),
    ),
    if (widget.onImportPcs != null)
      CheckboxListTile(
        key: const Key('goproxy-import-pcs'),
        contentPadding: EdgeInsets.zero,
        value: _importPcs,
        onChanged: (v) => setState(() => _importPcs = v ?? false),
        title: const Text('Add my Remote PCs\' opencode'),
        subtitle: const Text(
          'Each PC whose opencode web UI is on the network becomes a server '
          'that signs in by itself.',
        ),
      ),
    CheckboxListTile(
      key: const Key('goproxy-use-ai'),
      contentPadding: EdgeInsets.zero,
      value: _useForAi,
      onChanged: (v) => setState(() => _useForAi = v ?? false),
      title: const Text('Use GoProxy for AI editing'),
      subtitle: const Text(
        'Creates a GoProxy user "codeview" (its own usage in the statistics).',
      ),
    ),
    const SizedBox(height: 8),
    FilledButton.icon(
      key: const Key('goproxy-connect'),
      onPressed: _busy ? null : _connect,
      icon: const Icon(Icons.link_rounded),
      label: const Text('Connect'),
    ),
  ];

  List<Widget> _connected(ThemeData theme) {
    final c = _gp.connection;
    final state = _gp.state;
    return [
      Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(
            Icons.hub_rounded,
            color: _gp.error == null
                ? theme.colorScheme.primary
                : theme.colorScheme.error,
          ),
          title: Text(state == null ? 'GoProxy' : 'GoProxy ${state.version}'),
          subtitle: Text(
            '${Uri.parse(c.adminUrl).host} · user ${c.username}\n'
            '${_gp.summary}',
          ),
          isThreeLine: true,
          trailing: IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _gp.refreshing ? null : _gp.refresh,
          ),
        ),
      ),
      const SizedBox(height: 12),
      if (widget.onImportPcs != null)
        _action(
          key: 'goproxy-reimport',
          icon: Icons.computer_rounded,
          title: 'Import Remote PCs',
          subtitle:
              'Add or update the PCs\' opencode web UIs (asks the admin '
              'password, not stored).',
          onTap: _reimport,
        ),
      _action(
        key: 'goproxy-ai',
        icon: Icons.auto_awesome,
        title: 'Use GoProxy for AI editing',
        subtitle: 'Sets Settings > AI Editing to GoProxy with its own user.',
        onTap: () => _run(() => _setupAi(c)),
      ),
      if (widget.onOpenWebUi != null)
        _action(
          key: 'goproxy-webui',
          icon: Icons.open_in_browser_rounded,
          title: 'Open GoProxy web UI',
          subtitle:
              'Opens as a tab: PC actions, terminal and MCP keys need its '
              'web login.',
          onTap: () => widget.onOpenWebUi!(c.adminUrl),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const Key('goproxy-disconnect'),
        onPressed: _busy
            ? null
            : () => _run(() async {
                await _gp.disconnect();
                _log.add((true, 'Disconnected — codeview\'s token revoked'));
              }),
        icon: const Icon(Icons.link_off_rounded),
        label: const Text('Disconnect'),
      ),
    ];
  }

  Widget _action({
    required String key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) => ListTile(
    key: Key(key),
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    enabled: !_busy,
    onTap: onTap,
  );
}
