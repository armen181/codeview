import 'package:flutter/material.dart';

import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/models/server.dart';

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

Future<ServerFormResult?> showServerFormSheet(
  BuildContext context, {
  Server? existing,
}) {
  return showModalBottomSheet<ServerFormResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ServerFormSheet(existing: existing),
    ),
  );
}

class ServerFormSheet extends StatefulWidget {
  const ServerFormSheet({super.key, this.existing});

  final Server? existing;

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

  String? _validateName(String? value) {
    if (value == null || value.trim().isEmpty) return 'Enter a name';
    return null;
  }

  String? _validateUrl(String? value) {
    final v = value?.trim() ?? '';
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      return 'Enter a URL starting with http:// or https://';
    }
    return null;
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    // A DSH login link pasted as the URL: keep the clean address, load the
    // link once.
    final link = _type == ServerType.dsh ? parseDshLoginLink(_url.text) : null;
    final server = Server(
      id:
          widget.existing?.id ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim(),
      url: link != null ? dshServerBase(link) : _url.text.trim(),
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
                isEdit ? 'Edit server' : 'Add server',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              SegmentedButton<ServerType>(
                segments: const [
                  ButtonSegment(
                    value: ServerType.opencode,
                    label: Text('OpenCode'),
                    icon: Icon(Icons.code),
                  ),
                  ButtonSegment(
                    value: ServerType.dsh,
                    label: Text('DSH'),
                    icon: Icon(Icons.smart_toy_outlined),
                  ),
                  ButtonSegment(
                    value: ServerType.vscode,
                    label: Text('VS Code'),
                    icon: Icon(Icons.computer),
                  ),
                ],
                selected: {_type},
                onSelectionChanged: (selection) =>
                    setState(() => _type = selection.first),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: serverNameFieldKey,
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
                validator: _validateName,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: serverUrlFieldKey,
                controller: _url,
                decoration: InputDecoration(
                  labelText: 'URL',
                  hintText: _type == ServerType.dsh
                      ? 'http://192.168.1.10:3080/'
                      : 'http://192.168.1.10:4096',
                  helperText: _type == ServerType.dsh
                      ? "DSH's web UI, or paste DSH's login link to sign in"
                      : null,
                  helperMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
                validator: _validateUrl,
              ),
              const SizedBox(height: 12),
              if (_type != ServerType.dsh)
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
                ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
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
