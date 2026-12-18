import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/accounts_page.dart';
import 'package:codeview/goproxy/ui/admin_pages.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

Map<String, Object?> _m(Object? v) =>
    v is Map ? v.cast<String, Object?>() : <String, Object?>{};

int _i(Object? v, int fallback) => v is num ? v.toInt() : fallback;

/// GoProxy → More → Settings: every card of the web UI's Settings page.
class GpSettingsPage extends StatefulWidget {
  const GpSettingsPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<GpSettingsPage> createState() => _GpSettingsPageState();
}

class _GpSettingsPageState extends State<GpSettingsPage> {
  Map<String, Object?>? _raw;
  String? _error;
  int _pendingSignins = -1;

  GoProxyController get _gp => widget.controller;
  GoProxyClient get _api => _gp.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _api.settings();
      if (mounted) {
        setState(() {
          _raw = raw;
          _error = null;
        });
      }
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Saves only [patch]; a change of opencode's public address needs the
  /// web login.
  Future<void> _save(Map<String, Object?> patch, {bool web = false}) async {
    final result = web
        ? await gpWeb(
            context,
            _gp,
            (w, _) => w.saveSettings(patch),
            verb: 'Save',
          )
        : await gpCall(context, () => _api.saveSettings(patch));
    if (result == null || !mounted) return;
    final restart = result['restartRequired'];
    gpSnack(
      context,
      restart is List && restart.isNotEmpty
          ? 'Saved — restart GoProxy for ${restart.join(', ')}'
          : 'Saved',
    );
    await _load();
    await _gp.refresh();
  }

  Future<void> _countSignins() async {
    final s = await gpWeb(context, _gp, (w, _) => w.signins(), verb: 'Show');
    if (s != null && mounted) {
      setState(() => _pendingSignins = s.pending.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = _raw;
    return Scaffold(
      appBar: AppBar(
        title: const Text('GoProxy settings'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: raw == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : ListenableBuilder(
              listenable: _gp,
              builder: (context, _) => _body(context, raw, _gp.state),
            ),
    );
  }

  Widget _card(String title, List<Widget> children, {Key? key}) => Card(
    key: key,
    margin: const EdgeInsets.only(bottom: 8),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  Widget _switch(
    String title,
    bool value,
    ValueChanged<bool> onChanged, {
    String? subtitle,
    Key? key,
  }) => SwitchListTile(
    key: key,
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: value,
    onChanged: onChanged,
  );

  Widget _choice<T>({
    required String label,
    required T value,
    required Map<T, String> options,
    required ValueChanged<T> onChanged,
    Key? key,
  }) {
    final all = {...options, if (!options.containsKey(value)) value: '$value'};
    return DropdownButtonFormField<T>(
      key: key,
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: [
        for (final e in all.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: (v) {
        if (v != null && v != value) onChanged(v);
      },
    );
  }

  Future<void> _number(
    String title,
    String key,
    int current, {
    String label = 'Value',
  }) async {
    final v = await gpPrompt(
      context,
      title: title,
      label: label,
      initial: '$current',
    );
    final n = int.tryParse(v?.trim() ?? '');
    if (n != null && n != current) await _save({key: n});
  }

  Widget _body(BuildContext context, Map<String, Object?> raw, GpState? state) {
    final theme = Theme.of(context);
    final resolved = state?.settings ?? const <String, Object?>{};
    final oc = _m(raw['opencode']);
    final lowWrite = _m(raw['lowWrite']);
    final vision = _m(raw['visionBridge']);
    final aging = _m(raw['toolResultAging']);
    final gvpn = _m(raw['globalVpn']);
    final threshold = (raw['switchThreshold'] as num?)?.toDouble() ?? 0.95;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
      children: [
        const GpSection('Connection'),
        _card('Proxy', [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Proxy port'),
            subtitle: Text(
              '${raw['proxyPort']} · restart needed after a change',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () =>
                _number('Proxy port', 'proxyPort', _i(raw['proxyPort'], 4880)),
          ),
          SelectableText(
            '"baseURL": "http://127.0.0.1:${raw['proxyPort']}"',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ]),
        _card('Screenshots', [
          _choice<String>(
            label: 'Shrink screenshots before sending',
            value: '${raw['shrinkImages'] ?? ''}',
            options: const {
              '': 'Off',
              'medium': 'Medium (1024 px)',
              'small': 'Small (768 px)',
            },
            onChanged: (v) => _save({'shrinkImages': v}),
          ),
        ]),
        const GpSection('Accounts and quota'),
        _card('Global VPN', [
          _GlobalVpnForm(
            enabled: gvpn['enabled'] == true,
            authUser: '${gvpn['authUser'] ?? ''}',
            hasAuth: _m(resolved['globalVpn'])['hasAuth'] == true,
            onSave: (patch) => _save({'globalVpn': patch}),
          ),
        ]),
        _card('Switching', [
          Text('Switch at ${(threshold * 100).round()}% of a window'),
          _ThresholdSlider(
            value: threshold,
            onSaved: (v) => _save({'switchThreshold': v}),
          ),
          _choice<int>(
            label: 'Quota poll interval',
            value: _i(raw['pollIntervalSec'], 60),
            options: const {
              15: '15 s',
              30: '30 s',
              60: '1 min',
              120: '2 min',
              300: '5 min',
            },
            onChanged: (v) => _save({'pollIntervalSec': v}),
          ),
          const SizedBox(height: 8),
          _choice<int>(
            label: 'When all accounts are out of quota',
            value: _i(raw['quotaWaitHours'], 12),
            options: const {
              0: 'Answer at once (fail)',
              1: 'Wait up to 1 h',
              3: 'Wait up to 3 h',
              6: 'Wait up to 6 h',
              12: 'Wait up to 12 h',
              24: 'Wait up to 24 h',
              72: 'Wait up to 72 h',
            },
            onChanged: (v) => _save({'quotaWaitHours': v}),
          ),
          TextButton.icon(
            onPressed: () async {
              await gpCall(context, _api.recheckQuotas);
              if (context.mounted) gpSnack(context, 'Quotas re-checked');
            },
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Re-check quotas'),
          ),
        ]),
        const GpSection('Advanced'),
        _card('Startup and notifications', [
          _switch(
            'Start at login',
            raw['autostart'] == true,
            (v) => _save({'autostart': v}),
          ),
          _switch(
            'Desktop notifications',
            raw['notifications'] == true,
            (v) => _save({'notifications': v}),
          ),
        ]),
        _card('Kill switch', [
          _switch(
            'Routing on',
            !(state?.paused ?? false),
            (on) async {
              await gpCall(context, () => _api.setRoutingPaused(!on));
              await _gp.refresh();
            },
            subtitle: 'Off: every request fails fast',
          ),
        ]),
        const GpSection('Storage'),
        _card('Request capture', [
          _switch(
            'Capture request bodies',
            raw['captureBodies'] == true,
            (v) => _save({'captureBodies': v}),
            subtitle: 'Needed for Replay; turning it off deletes them',
          ),
          _switch(
            'Capture responses',
            raw['captureResponses'] == true,
            (v) => _save({'captureResponses': v}),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Max bodies (MB)'),
            subtitle: Text('${raw['replayMaxBodiesMB'] ?? '—'}'),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _number(
              'Max bodies',
              'replayMaxBodiesMB',
              _i(raw['replayMaxBodiesMB'], 100),
              label: 'MB',
            ),
          ),
        ]),
        _card('Vision bridge', [
          _switch(
            'Describe images for models without vision',
            vision['enabled'] == true,
            (v) => _save({
              'visionBridge': {...vision, 'enabled': v},
            }),
          ),
          _choice<String>(
            label: 'Provider',
            value: '${vision['provider'] ?? ''}',
            options: const {
              '': 'Auto',
              'opencode': 'OpenCode Go',
              'commandcode': 'Command Code',
              'open-design': 'Open-Design',
            },
            onChanged: (v) => _save({
              'visionBridge': {...vision, 'provider': v},
            }),
          ),
          const SizedBox(height: 8),
          _choice<String>(
            label: 'Effort',
            value: '${vision['effort'] ?? ''}',
            options: const {
              '': 'Default',
              'low': 'Low',
              'medium': 'Medium',
              'high': 'High',
            },
            onChanged: (v) => _save({
              'visionBridge': {...vision, 'effort': v},
            }),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Vision model'),
            subtitle: Text(
              '${vision['visionModel'] ?? ''}'.isEmpty
                  ? 'Auto (cheapest)'
                  : '${vision['visionModel']}',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () async {
              final v = await gpPrompt(
                context,
                title: 'Vision model',
                label: 'Model id (empty = cheapest)',
                initial: '${vision['visionModel'] ?? ''}',
              );
              if (v != null) {
                await _save({
                  'visionBridge': {...vision, 'visionModel': v.trim()},
                });
              }
            },
          ),
        ]),
        _card('Tool result aging', [
          _switch(
            'Shorten old tool results',
            aging['enabled'] == true,
            (v) => _save({
              'toolResultAging': {...aging, 'enabled': v},
            }),
          ),
          for (final (key, label, fallback) in const [
            ('minBytes', 'Min size (bytes)', 32768),
            ('frontier', 'Keep newest N untouched', 4),
            ('retentionTTLDays', 'Keep originals (days, 0 = off)', 0),
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label),
              subtitle: Text('${aging[key] ?? fallback}'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () async {
                final v = await gpPrompt(
                  context,
                  title: label,
                  label: label,
                  initial: '${aging[key] ?? fallback}',
                );
                final n = int.tryParse(v?.trim() ?? '');
                if (n != null) {
                  await _save({
                    'toolResultAging': {...aging, key: n},
                  });
                }
              },
            ),
          if (state?.raw['toolResultAging'] is Map)
            Text(() {
              final t = _m(state!.raw['toolResultAging']);
              return '${t['aged'] ?? 0} aged · ${fmtCount((t['bytesSaved'] as num?) ?? 0)} bytes saved'
                  ' · ${t['retentionFiles'] ?? 0} originals kept';
            }(), style: theme.textTheme.labelSmall),
          TextButton(
            onPressed: () async {
              final dry = await gpCall(context, () => _api.agingPurge());
              if (dry == null || !context.mounted) return;
              if (await gpConfirm(
                context,
                title: 'Purge kept originals',
                body:
                    '${dry['purged']} files (${fmtCount((dry['bytes'] as num?) ?? 0)} bytes) would be deleted.',
                ok: 'Purge',
                danger: true,
              )) {
                if (!context.mounted) return;
                await gpCall(context, () => _api.agingPurge(confirm: true));
                if (context.mounted) gpSnack(context, 'Purged');
              }
            },
            child: const Text('Purge originals…'),
          ),
        ]),
        _card('Low-write mode (SD cards)', [
          _switch(
            'Low-write mode',
            lowWrite['enabled'] == true,
            (v) => _save({
              'lowWrite': {'enabled': v},
            }),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Memory for logs (MB, 32–200)'),
            subtitle: Text('${lowWrite['memoryMB'] ?? 64}'),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () async {
              final v = await gpPrompt(
                context,
                title: 'Memory',
                label: 'MB',
                initial: '${lowWrite['memoryMB'] ?? 64}',
              );
              final n = int.tryParse(v?.trim() ?? '');
              if (n != null) {
                await _save({
                  'lowWrite': {'memoryMB': n},
                });
              }
            },
          ),
        ]),
        _card('Backup', [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                onPressed: () =>
                    _export(() => _api.exportConfig(), 'Config (no keys)'),
                child: const Text('Copy config'),
              ),
              OutlinedButton(
                onPressed: () => _export(
                  () => _api.exportConfig(keys: true),
                  'Config with keys',
                ),
                child: const Text('Copy config + keys'),
              ),
              OutlinedButton(
                onPressed: () => _export(_api.exportRequests, 'Request log'),
                child: const Text('Copy request log'),
              ),
              OutlinedButton(
                onPressed: () => _export(_api.exportStats, 'Statistics'),
                child: const Text('Copy statistics'),
              ),
              FilledButton.tonal(
                key: const Key('goproxy-import-config'),
                onPressed: _import,
                child: const Text('Import config…'),
              ),
            ],
          ),
        ]),
        _card('API tokens (phone apps)', [
          DeviceTokensSection(controller: _gp),
        ]),
        _card('opencode', [
          _OpencodeForm(
            opencode: oc,
            onSave: (patch, addressChanged) =>
                _save({'opencode': patch}, web: addressChanged),
          ),
          const Divider(),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                key: const Key('goproxy-connect-command'),
                onPressed: () async {
                  final c = await gpWeb(
                    context,
                    _gp,
                    (w, _) => w.opencodeConnect(),
                    verb: 'Show',
                  );
                  if (c == null || !context.mounted) return;
                  await showSecretOnce(
                    context,
                    title: 'Connect opencode by hand',
                    secret: c.command,
                    note: 'Run on the PC, then approve the sign-in here.',
                  );
                },
                child: const Text('Connect by hand'),
              ),
              OutlinedButton(
                key: const Key('goproxy-review-signins'),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SigninsPage(controller: _gp),
                    ),
                  );
                  await _countSignins();
                },
                child: Text(
                  _pendingSignins < 0
                      ? 'Review sign-ins'
                      : 'Review sign-ins ($_pendingSignins waiting)',
                ),
              ),
            ],
          ),
        ]),
        const GpSection('AI access and PCs'),
        _card('Remote PCs', [
          _choice<int>(
            label: 'Check Remote PCs',
            value: _i(raw['machineCheckSec'], 60),
            options: const {
              0: 'Off',
              30: 'Every 30 s',
              60: 'Every minute',
              120: 'Every 2 min',
              300: 'Every 5 min',
              900: 'Every 15 min',
            },
            onChanged: (v) => _save({'machineCheckSec': v}),
          ),
        ]),
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            key: const Key('goproxy-open-mcp'),
            leading: const Icon(Icons.smart_toy_outlined),
            title: const Text('AI access to Remote PCs (MCP)'),
            subtitle: const Text('Switch, keys and the PCs each key may use'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => McpPage(controller: _gp)),
            ),
          ),
        ),
        const GpSection('Other'),
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: const Icon(Icons.article_outlined),
            title: const Text('Daemon log'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LogsPage(controller: _gp),
              ),
            ),
          ),
        ),
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            key: const Key('goproxy-advanced-settings'),
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Advanced settings'),
            subtitle: const Text(
              'Binds, allowed hosts, proxy token, redaction, peak hours, '
              'cache guard, failover…',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      RawSettingsPage(controller: _gp, settings: raw),
                ),
              );
              await _load();
            },
          ),
        ),
        if (state != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              'goproxyd ${state.version} · admin ${state.settings['adminPort'] ?? 4881}'
              ' · proxy ${state.proxyPort}',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall,
            ),
          ),
      ],
    );
  }

  Future<void> _export(Future<String> Function() call, String what) async {
    final text = await gpCall(context, call);
    if (text == null || !mounted) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      gpSnack(context, '$what copied (${fmtCount(text.length)} characters)');
    }
  }

  Future<void> _import() async {
    final field = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import config'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'REPLACES accounts, users and the admin login. Paste a config '
              'exported with keys.',
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('goproxy-import-text'),
              controller: field,
              maxLines: 8,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('goproxy-import-ok'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(field.text),
            child: const Text('Replace config'),
          ),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    final r = await gpWeb(
      context,
      _gp,
      (w, _) => w.importConfig(text),
      verb: 'Import',
    );
    if (r == null || !mounted) return;
    gpSnack(
      context,
      'Imported: ${r['accounts']} accounts, ${r['users'] ?? 0} users',
    );
    await _load();
    await _gp.refresh();
  }
}

class _ThresholdSlider extends StatefulWidget {
  const _ThresholdSlider({required this.value, required this.onSaved});

  final double value;
  final ValueChanged<double> onSaved;

  @override
  State<_ThresholdSlider> createState() => _ThresholdSliderState();
}

class _ThresholdSliderState extends State<_ThresholdSlider> {
  late double _v = widget.value.clamp(0.5, 1.0);

  @override
  Widget build(BuildContext context) => Slider(
    key: const Key('goproxy-threshold'),
    value: _v,
    min: 0.5,
    max: 1.0,
    divisions: 50,
    label: _v.toStringAsFixed(2),
    onChanged: (v) => setState(() => _v = v),
    onChangeEnd: (v) => widget.onSaved(double.parse(v.toStringAsFixed(2))),
  );
}

class _GlobalVpnForm extends StatefulWidget {
  const _GlobalVpnForm({
    required this.enabled,
    required this.authUser,
    required this.hasAuth,
    required this.onSave,
  });

  final bool enabled;
  final String authUser;
  final bool hasAuth;
  final ValueChanged<Map<String, Object?>> onSave;

  @override
  State<_GlobalVpnForm> createState() => _GlobalVpnFormState();
}

class _GlobalVpnFormState extends State<_GlobalVpnForm> {
  late bool _enabled = widget.enabled;
  late final _user = TextEditingController(text: widget.authUser);
  final _pass = TextEditingController();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Send every account through the VPN'),
        value: _enabled,
        onChanged: (v) => setState(() => _enabled = v),
      ),
      TextField(
        controller: _user,
        decoration: const InputDecoration(labelText: 'Service username'),
      ),
      TextField(
        controller: _pass,
        obscureText: true,
        decoration: InputDecoration(
          labelText: 'Service password',
          hintText: widget.hasAuth ? '•••••• (stored; empty keeps it)' : null,
        ),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: () => widget.onSave({
          'enabled': _enabled,
          'authUser': _user.text.trim(),
          if (_pass.text.isNotEmpty) 'authPass': _pass.text,
        }),
        child: const Text('Save VPN'),
      ),
    ],
  );
}

class _OpencodeForm extends StatefulWidget {
  const _OpencodeForm({required this.opencode, required this.onSave});

  final Map<String, Object?> opencode;

  /// (the opencode block, whether the public address changed).
  final void Function(Map<String, Object?> patch, bool addressChanged) onSave;

  @override
  State<_OpencodeForm> createState() => _OpencodeFormState();
}

class _OpencodeFormState extends State<_OpencodeForm> {
  late final _url = TextEditingController(
    text: '${widget.opencode['publicURL'] ?? ''}',
  );
  late final _provider = TextEditingController(
    text: '${widget.opencode['providerID'] ?? ''}',
  );
  late final _workspace = TextEditingController(
    text: '${widget.opencode['workspaceName'] ?? ''}',
  );
  late int _timeout = _i(widget.opencode['headerTimeoutSec'], 0);

  @override
  Widget build(BuildContext context) {
    const choices = {
      0: 'Default (10 min)',
      300: '5 min',
      600: '10 min',
      900: '15 min',
      1200: '20 min',
      1800: '30 min',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('goproxy-oc-url'),
          controller: _url,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Address opencode uses',
            hintText: 'http://<this PC>:4880',
          ),
        ),
        TextField(
          controller: _provider,
          decoration: const InputDecoration(labelText: 'Provider name'),
        ),
        TextField(
          controller: _workspace,
          decoration: const InputDecoration(labelText: 'Workspace name'),
        ),
        DropdownButtonFormField<int>(
          initialValue: _timeout,
          decoration: const InputDecoration(
            labelText: 'Wait for the first answer',
          ),
          items: [
            for (final e in {
              ...choices,
              if (!choices.containsKey(_timeout))
                _timeout: '${_timeout ~/ 60} min',
            }.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => _timeout = v ?? _timeout),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('goproxy-oc-save'),
          onPressed: () => widget.onSave({
            'publicURL': _url.text.trim(),
            'providerID': _provider.text.trim(),
            'workspaceName': _workspace.text.trim(),
            'models': widget.opencode['models'] ?? const <String>[],
            'modelsSet': widget.opencode['modelsSet'] ?? false,
            'headerTimeoutSec': _timeout,
          }, _url.text.trim() != '${widget.opencode['publicURL'] ?? ''}'),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Every setting as JSON — for the ones GoProxy's web UI has no control
/// for. Saves only the top-level keys that changed.
class RawSettingsPage extends StatefulWidget {
  const RawSettingsPage({
    super.key,
    required this.controller,
    required this.settings,
  });

  final GoProxyController controller;
  final Map<String, Object?> settings;

  @override
  State<RawSettingsPage> createState() => _RawSettingsPageState();
}

class _RawSettingsPageState extends State<RawSettingsPage> {
  late final _text = TextEditingController(
    text: const JsonEncoder.withIndent('  ').convert(widget.settings),
  );
  String? _problem;

  Future<void> _save() async {
    Map<String, Object?> edited;
    try {
      final decoded = jsonDecode(_text.text);
      if (decoded is! Map) throw const FormatException('not an object');
      edited = decoded.cast<String, Object?>();
    } on FormatException catch (e) {
      setState(() => _problem = 'Not valid JSON: ${e.message}');
      return;
    }
    final patch = <String, Object?>{
      for (final e in edited.entries)
        if (jsonEncode(e.value) != jsonEncode(widget.settings[e.key]))
          e.key: e.value,
    };
    // A redacted secret stays as it is.
    if (patch['proxyToken'] == '') patch.remove('proxyToken');
    if (patch.isEmpty) {
      setState(() => _problem = 'Nothing changed');
      return;
    }
    final binds = patch.keys.any((k) => k == 'proxyBind' || k == 'adminBind');
    if (binds) patch['confirmLanBind'] = true;
    final web = patch.containsKey('opencode');
    final gp = widget.controller;
    final result = web
        ? await gpWeb(
            context,
            gp,
            (w, _) => w.saveSettings(patch),
            verb: 'Save',
          )
        : await gpCall(context, () => gp.api.saveSettings(patch));
    if (result == null || !mounted) return;
    final restart = result['restartRequired'];
    gpSnack(
      context,
      'Saved ${patch.keys.where((k) => k != 'confirmLanBind').join(', ')}'
      '${restart is List && restart.isNotEmpty ? ' — restart GoProxy for ${restart.join(', ')}' : ''}',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Advanced settings'),
      actions: [
        TextButton(
          key: const Key('goproxy-raw-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            'Edit any value; only changed keys are sent. null resets a key to '
            'its default. Secrets show empty and stay as they are. A LAN bind '
            'needs a proxy token or an API user.${_problem == null ? '' : '\n\n$_problem'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: TextField(
            key: const Key('goproxy-raw-text'),
            controller: _text,
            maxLines: null,
            expands: true,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.all(12),
              border: InputBorder.none,
            ),
          ),
        ),
      ],
    ),
  );
}
