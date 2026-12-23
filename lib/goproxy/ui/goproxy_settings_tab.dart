import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_ai.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connect.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';

typedef GoProxyConnectFn =
    Future<GoProxyConnectResult> Function({
      required String address,
      required String username,
      required String password,
      required String deviceName,
    });

/// Lets the user choose which of GoProxy's Remote PCs become codeview servers
/// (HomeScreen owns the list), and says itself what goes wrong. [session] is a
/// WEB session client with its [password], right after the login; without it
/// one is made when it is needed. Null: nothing was imported.
typedef GoProxyImportFn =
    Future<PcImportPlan?> Function(
      BuildContext context, {
      GoProxyClient? session,
      String? password,
    });

/// Settings > GoProxy: connect once (the admin password is kept on the
/// phone, encrypted, only when "Remember" is ticked), choose which Remote
/// PCs become servers, wire AI editing, disconnect.
class GoProxySettingsTab extends StatefulWidget {
  const GoProxySettingsTab({
    super.key,
    required this.controller,
    this.connect = connectGoProxy,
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
  bool _rememberPassword = true;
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
    if (_rememberPassword) await _gp.rememberPassword(password);
    if (_importPcs) {
      await _import(
        session: GoProxyClient(
          adminUrl: result.connection.adminUrl,
          token: result.sessionToken,
        ),
        password: password,
      );
    }
    if (_useForAi) await _setupAi(result.connection);
    await _gp.refresh();
  });

  /// The choice shows its own progress.
  Future<void> _import({GoProxyClient? session, String? password}) async {
    final import = widget.onImportPcs;
    if (import == null || !mounted) return;
    final plan = await _whileIdle(
      () => import(context, session: session, password: password),
    );
    if (plan != null) _log.add((true, 'Remote PCs: ${plan.summary}'));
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

  /// Something is open that waits for the user: nothing else runs, so the
  /// progress bar is hidden.
  Future<T> _whileIdle<T>(Future<T> Function() open) async {
    setState(() => _busy = false);
    try {
      return await open();
    } finally {
      if (mounted) setState(() => _busy = true);
    }
  }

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
      'sessions in the drawer, your Remote PCs as servers, and AI editing '
      'through your own accounts.',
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
        helperText: 'Creates codeview\'s own token',
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          tooltip: _showPassword ? 'Hide the password' : 'Show the password',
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
        title: const Text('Add my Remote PCs'),
        subtitle: const Text(
          'You choose what becomes a server: opencode, DSH or a terminal.',
        ),
      ),
    CheckboxListTile(
      key: const Key('goproxy-remember-password'),
      contentPadding: EdgeInsets.zero,
      value: _rememberPassword,
      onChanged: (v) => setState(() => _rememberPassword = v ?? false),
      title: const Text('Remember the admin password on this phone'),
      subtitle: const Text(
        'Encrypted. The terminal and PC changes then don\'t ask for it.',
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
          trailing: ValueListenableBuilder(
            valueListenable: _gp.refreshing,
            builder: (context, refreshing, _) => IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: refreshing ? null : _gp.refresh,
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      if (widget.onImportPcs != null)
        _action(
          key: 'goproxy-reimport',
          icon: Icons.computer_rounded,
          title: 'Import Remote PCs',
          subtitle: 'Choose which web UIs and terminals become servers.',
          onTap: () => _run(_import),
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
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          _gp.passwordRemembered ? Icons.key_rounded : Icons.key_off_rounded,
        ),
        title: Text(
          _gp.passwordRemembered
              ? 'Admin password remembered'
              : 'Admin password not remembered',
        ),
        subtitle: Text(
          _gp.passwordRemembered
              ? 'Encrypted on this phone; used for the terminal and PC changes.'
              : 'Asked when a step needs it ("Remember" keeps it).',
        ),
        trailing: _gp.passwordRemembered
            ? TextButton(
                key: const Key('goproxy-forget-password'),
                onPressed: _gp.forgetPassword,
                child: const Text('Forget'),
              )
            : null,
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const Key('goproxy-disconnect'),
        onPressed: _busy ? null : _disconnect,
        icon: const Icon(Icons.link_off_rounded),
        label: const Text('Disconnect'),
      ),
    ];
  }

  Future<void> _disconnect() async {
    if (!await gpConfirm(
      context,
      title: 'Disconnect from GoProxy?',
      body:
          'codeview gives its access back and forgets the admin password. '
          'The servers in the drawer stay.',
      ok: 'Disconnect',
      danger: true,
    )) {
      return;
    }
    await _run(() async {
      if (await _gp.disconnect()) {
        _log.add((true, 'Disconnected; codeview\'s token is revoked'));
      } else {
        _log
          ..add((true, 'Disconnected'))
          ..add((
            false,
            'GoProxy did not take codeview\'s token back. Delete it in '
                'GoProxy: Settings → API tokens.',
          ));
      }
    });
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
