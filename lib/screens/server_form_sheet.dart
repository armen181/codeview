import 'package:flutter/material.dart';

import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/utils/server_check.dart';
import 'package:codeview/utils/urls.dart';
import 'package:codeview/widgets/server_icon.dart';

/// Stable field keys — the integration suite and tests select fields by
/// these, never by index.
const Key serverNameFieldKey = Key('server-name');
const Key serverUrlFieldKey = Key('server-url');
const Key serverPasswordFieldKey = Key('server-password');

/// What the form saved: the server, and — for a DSH server whose URL was
/// pasted as DSH's login link — that link, to be loaded ONCE for sign-in
/// (never stored).
class ServerFormResult {
  const ServerFormResult(this.server, {this.signInLink});

  final Server server;
  final Uri? signInLink;
}

/// [check] is a test seam (else [checkServer]).
Future<ServerFormResult?> showServerFormSheet(
  BuildContext context, {
  Server? existing,
  Future<ServerCheck> Function(Uri url, {String? password}) check = checkServer,
}) {
  return showModalBottomSheet<ServerFormResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ServerFormSheet(existing: existing, check: check),
    ),
  );
}

class ServerFormSheet extends StatefulWidget {
  const ServerFormSheet({super.key, this.existing, this.check = checkServer});

  final Server? existing;
  final Future<ServerCheck> Function(Uri url, {String? password}) check;

  @override
  State<ServerFormSheet> createState() => _ServerFormSheetState();
}

class _ServerFormSheetState extends State<ServerFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _password;
  late ServerType _type;
  bool _obscurePassword = true;

  /// "Check": running, and what it found (null: nothing to say).
  bool _checking = false;
  ServerCheck? _found;
  int _checkRun = 0;

  /// What was found was about another address or password.
  void _dropCheck() {
    _checkRun++;
    if (_checking || _found != null) {
      setState(() {
        _checking = false;
        _found = null;
      });
    }
  }

  Future<void> _check() async {
    final address = normalizeUrl(_url.text);
    if (address == null) {
      _formKey.currentState!.validate();
      return;
    }
    final run = ++_checkRun;
    setState(() {
      _checking = true;
      _found = null;
    });
    final found = await widget.check(
      Uri.parse(address),
      password: _password.text,
    );
    if (!mounted || run != _checkRun) return;
    setState(() {
      _checking = false;
      _found = found;
      // The answer says what it is; the user need not know.
      _type = found.type ?? _type;
    });
  }

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?.name ?? '');
    _url = TextEditingController(text: widget.existing?.url ?? '');
    _password = TextEditingController(text: widget.existing?.password ?? '');
    _type = widget.existing?.type ?? ServerType.opencode;
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _validateUrl(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return 'Enter the address';
    if (normalizeUrl(v) == null) {
      return 'That is not an address. Example: 192.168.1.10:4096';
    }
    return null;
  }

  /// A pasted DSH login link says what kind of server it is.
  void _onUrlChanged(String value) {
    _dropCheck();
    if (_type == ServerType.dsh || parseDshLoginLink(value) == null) return;
    setState(() => _type = ServerType.dsh);
  }

  bool get _hasPassword => _type != ServerType.dsh && !_isTerminal;

  /// A PC's terminal: GoProxy knows where it is, only the name is the user's.
  bool get _isTerminal => widget.existing?.type == ServerType.terminal;

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    if (_isTerminal) {
      final server = widget.existing!;
      final name = _name.text.trim();
      Navigator.of(context).pop(
        ServerFormResult(name.isEmpty ? server : server.copyWith(name: name)),
      );
      return;
    }
    // A DSH login link pasted as the URL: keep the clean address, load the
    // link once. Its token must not be saved, whatever type is chosen.
    final address = normalizeUrl(_url.text)!;
    final link = parseDshLoginLink(address);
    if (link != null) _type = ServerType.dsh;
    final name = _name.text.trim();
    final server = Server(
      id:
          widget.existing?.id ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.isEmpty ? displayNameForUrl(address) : name,
      url: link != null ? dshServerBase(link) : address,
      type: _type,
      password:
          (_type == ServerType.opencode || _type == ServerType.vscode) &&
              _password.text.isNotEmpty
          ? _password.text
          : null,
      // Keep the server's own runtime flags when editing (they are
      // controlled elsewhere, not part of the form).
      zoomPortrait: widget.existing?.zoomPortrait ?? 100,
      zoomLandscape: widget.existing?.zoomLandscape ?? 100,
      pcMode: widget.existing?.pcMode ?? false,
      temporary: widget.existing?.temporary ?? false,
    );
    Navigator.of(context).pop(ServerFormResult(server, signInLink: link));
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isTerminal
                    ? 'Edit terminal'
                    : isEdit
                    ? 'Edit server'
                    : 'Add server',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              if (!_isTerminal) ...[
                SegmentedButton<ServerType>(
                  segments: const [
                    ButtonSegment(
                      value: ServerType.opencode,
                      label: Text('OpenCode'),
                      icon: ServerIcon.ofType(ServerType.opencode, size: 20),
                    ),
                    ButtonSegment(
                      value: ServerType.dsh,
                      label: Text('DSH'),
                      icon: ServerIcon.ofType(ServerType.dsh, size: 20),
                    ),
                    ButtonSegment(
                      value: ServerType.vscode,
                      label: Text('VS Code'),
                      icon: ServerIcon.ofType(ServerType.vscode, size: 20),
                    ),
                  ],
                  selected: {_type},
                  onSelectionChanged: (selection) =>
                      setState(() => _type = selection.first),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: serverUrlFieldKey,
                  controller: _url,
                  decoration: InputDecoration(
                    labelText: 'Address',
                    hintText: _type == ServerType.dsh
                        ? '192.168.1.10:3080'
                        : '192.168.1.10:4096',
                    helperText: _type == ServerType.dsh
                        ? "DSH's web UI, or paste DSH's login link to sign in"
                        : null,
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                  validator: _validateUrl,
                  onChanged: _onUrlChanged,
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                key: serverNameFieldKey,
                controller: _name,
                decoration: InputDecoration(
                  labelText: _isTerminal ? 'Name' : 'Name (optional)',
                  helperText: _isTerminal
                      ? null
                      : 'Empty: named after the address',
                  border: const OutlineInputBorder(),
                ),
                textCapitalization: TextCapitalization.sentences,
                textInputAction: _hasPassword
                    ? TextInputAction.next
                    : TextInputAction.done,
                onFieldSubmitted: _hasPassword ? null : (_) => _save(),
              ),
              const SizedBox(height: 12),
              if (_hasPassword)
                TextFormField(
                  key: serverPasswordFieldKey,
                  controller: _password,
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    labelText: 'Password (optional)',
                    helperText: _type == ServerType.vscode
                        ? 'Signs into code-server automatically'
                        : "Username is always 'opencode'",
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword
                          ? 'Show password'
                          : 'Hide password',
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility
                            : Icons.visibility_off,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => _dropCheck(),
                  onFieldSubmitted: (_) => _save(),
                ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _found == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _CheckResult(found: _found!),
                      ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  if (!_isTerminal)
                    TextButton.icon(
                      key: const Key('server-check'),
                      onPressed: _checking ? null : _check,
                      icon: _checking
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check_rounded),
                      label: Text(_checking ? 'Checking…' : 'Check'),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _save, child: const Text('Save')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What "Check" found, in one line.
class _CheckResult extends StatelessWidget {
  const _CheckResult({required this.found});

  final ServerCheck found;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, color) = switch (found.state) {
      ServerCheckState.ok => (
        Icons.check_circle_rounded,
        Colors.green.shade600,
      ),
      ServerCheckState.needsPassword => (
        Icons.key_rounded,
        theme.colorScheme.primary,
      ),
      _ => (Icons.error_outline_rounded, theme.colorScheme.error),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              describeServerCheck(found),
              key: const Key('server-check-result'),
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
