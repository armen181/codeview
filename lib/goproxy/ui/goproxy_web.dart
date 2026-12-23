import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';

void gpSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// What to do when GoProxy does not know a route: it is older than codeview.
/// Null = another failure.
String? gpOlder(GoProxyException e) => e.status == 404
    ? 'This GoProxy is older than codeview. Update GoProxy to use this page.'
    : null;

/// Runs [action] with GoProxy's web login (asks the admin password when
/// needed — see [GoProxyController.withWeb]); a failure becomes a
/// snackbar. Null = cancelled or failed.
Future<T?> gpWeb<T>(
  BuildContext context,
  GoProxyController gp,
  Future<T> Function(GoProxyClient web, String? password) action, {
  String verb = 'Continue',
}) async {
  try {
    return await gp.withWeb(
      () => askGoProxyAdminPassword(
        context,
        username: gp.connection.username,
        action: verb,
      ),
      action,
    );
  } on GoProxyException catch (e) {
    if (context.mounted) gpSnack(context, e.message);
    return null;
  }
}

/// A device-token call; a failure becomes a snackbar.
Future<T?> gpCall<T>(BuildContext context, Future<T> Function() call) async {
  try {
    return await call();
  } on GoProxyException catch (e) {
    if (context.mounted) gpSnack(context, e.message);
    return null;
  }
}

Future<bool> gpConfirm(
  BuildContext context, {
  required String title,
  required String body,
  String ok = 'OK',
  bool danger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('gp-confirm-ok'),
          style: danger
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                )
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// One-field text prompt (rename, …). Null = cancelled.
Future<String?> gpPrompt(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  bool obscure = false,
  String ok = 'Save',
}) {
  final field = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('gp-prompt-field'),
        controller: field,
        autofocus: true,
        obscureText: obscure,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('gp-prompt-ok'),
          onPressed: () => Navigator.of(context).pop(field.text),
          child: Text(ok),
        ),
      ],
    ),
  );
}
