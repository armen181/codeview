import 'package:flutter/material.dart';

/// Result of the HTTP auth dialog: the entered credentials, or null when
/// the user cancelled.
typedef HttpAuthCredentials = ({String username, String password});

/// Shows a manual-login dialog for an HTTP Basic auth challenge.
///
/// [defaultUsername] pre-fills the username field (opencode's username is
/// always 'opencode'). Nothing is stored here — the caller decides whether
/// to persist the returned credentials (see ServerWebView.onManualAuth).
/// Returns the entered credentials on "Sign in", null on "Cancel".
Future<HttpAuthCredentials?> showHttpAuthDialog(
  BuildContext context, {
  required String host,
  String defaultUsername = '',
}) {
  return showDialog<HttpAuthCredentials>(
    context: context,
    builder: (context) =>
        HttpAuthDialog(host: host, defaultUsername: defaultUsername),
  );
}

class HttpAuthDialog extends StatefulWidget {
  const HttpAuthDialog({
    super.key,
    required this.host,
    this.defaultUsername = '',
  });

  final String host;
  final String defaultUsername;

  @override
  State<HttpAuthDialog> createState() => _HttpAuthDialogState();
}

class _HttpAuthDialogState extends State<HttpAuthDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _username = TextEditingController(
    text: widget.defaultUsername,
  );
  final _password = TextEditingController();
  bool _obscurePassword = true;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(
      context,
    ).pop((username: _username.text.trim(), password: _password.text));
  }

  @override
  Widget build(BuildContext context) {
    // Only the password is missing when the user name is fixed.
    final knowsUser = widget.defaultUsername.isNotEmpty;
    return AlertDialog(
      scrollable: true, // the keyboard leaves little room in landscape
      title: Text('Sign in to ${widget.host}'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _username,
              autofocus: !knowsUser,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Username',
                border: OutlineInputBorder(),
              ),
              validator: (value) =>
                  (value == null || value.isEmpty) ? 'Enter a username' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              autofocus: knowsUser,
              textInputAction: TextInputAction.done,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: 'Password',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscurePassword ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              validator: (value) =>
                  (value == null || value.isEmpty) ? 'Enter a password' : null,
              onFieldSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Sign in')),
      ],
    );
  }
}
