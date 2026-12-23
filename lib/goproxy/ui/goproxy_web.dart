import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';

void gpSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Puts [text] on the clipboard and says so. Android refuses very long ones.
Future<void> gpCopy(
  BuildContext context,
  String text, {
  String done = 'Copied',
}) async {
  var said = done;
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on PlatformException {
    said = 'Too long to copy';
  }
  if (context.mounted) gpSnack(context, said);
}

/// What to do when GoProxy does not know a route: it is older than codeview.
/// Null = another failure.
String? gpOlder(GoProxyException e) => e.status == 404
    ? 'This GoProxy is older than codeview. Update GoProxy to use this page.'
    : null;

/// Loads what a page shows. While there is nothing to show yet, [loadProblem]
/// says why (for [GpWaiting]); later a failure keeps the page and is said in a
/// snackbar.
mixin GpPageLoad<W extends StatefulWidget> on State<W> {
  String? loadProblem;

  /// Hands what [read] gives to [show], inside setState. [read] gives null
  /// when the password prompt was cancelled. [empty] = the page has nothing
  /// to show yet. [routeKnown]: 404 does not mean an older GoProxy.
  Future<void> loadPage<T>(
    Future<T?> Function() read,
    void Function(T value) show, {
    required bool empty,
    bool routeKnown = false,
  }) async {
    if (loadProblem != null) setState(() => loadProblem = null);
    T? value;
    var problem = '';
    try {
      value = await read();
    } on GoProxyException catch (e) {
      problem = (routeKnown ? null : gpOlder(e)) ?? e.message;
    }
    if (!mounted) return;
    if (value != null) {
      final v = value;
      setState(() => show(v));
    } else if (empty) {
      setState(
        () => loadProblem = problem.isEmpty
            ? "This page needs GoProxy's admin password."
            : problem,
      );
    } else if (problem.isNotEmpty) {
      gpSnack(context, problem);
    }
  }
}

/// Runs [action] with GoProxy's web login (asks the admin password when
/// needed — see [GoProxyController.withWeb]). Null = cancelled.
Future<T?> gpAskWeb<T>(
  BuildContext context,
  GoProxyController gp,
  Future<T> Function(GoProxyClient web, String? password) action, {
  String verb = 'Continue',
}) => gp.withWeb(
  () => askGoProxyAdminPassword(
    context,
    username: gp.connection.username,
    action: verb,
  ),
  action,
);

/// [gpAskWeb]; a failure becomes a snackbar. Null = cancelled or failed.
Future<T?> gpWeb<T>(
  BuildContext context,
  GoProxyController gp,
  Future<T> Function(GoProxyClient web, String? password) action, {
  String verb = 'Continue',
}) async {
  try {
    return await gpAskWeb(context, gp, action, verb: verb);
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

/// [gpWeb] for an action without an answer: true only when GoProxy did it.
/// False = cancelled or failed (the failure is already shown).
Future<bool> gpWebDone(
  BuildContext context,
  GoProxyController gp,
  Future<void> Function(GoProxyClient web, String? password) action, {
  String verb = 'Continue',
}) async =>
    await gpWeb(context, gp, (web, password) async {
      await action(web, password);
      return true;
    }, verb: verb) ??
    false;

/// [gpCall] for a call without an answer: true only when GoProxy did it.
Future<bool> gpCallDone(
  BuildContext context,
  Future<void> Function() call,
) async =>
    await gpCall(context, () async {
      await call();
      return true;
    }) ??
    false;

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

/// One-field text prompt (rename, …). Null = cancelled. [check] says what is
/// wrong with the text (null = nothing); the prompt stays open then.
Future<String?> gpPrompt(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  bool obscure = false,
  String ok = 'Save',
  TextInputType? keyboardType,
  String? Function(String text)? check,
}) => showDialog<String>(
  context: context,
  builder: (_) => _PromptDialog(
    title: title,
    label: label,
    initial: initial,
    obscure: obscure,
    ok: ok,
    keyboardType: keyboardType,
    check: check,
  ),
);

/// Asks for an amount of money. Null = cancelled.
Future<double?> gpPromptAmount(
  BuildContext context, {
  required String title,
  required String label,
  required String initial,
}) async {
  final text = await gpPrompt(
    context,
    title: title,
    label: label,
    initial: initial,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    check: (v) =>
        readAmount(v) == null ? 'Enter a number, such as 25 or 10.50' : null,
  );
  return text == null ? null : readAmount(text);
}

/// Asks for a whole number. Null = cancelled.
Future<int?> gpPromptCount(
  BuildContext context, {
  required String title,
  required String label,
  required String initial,
}) async {
  final text = await gpPrompt(
    context,
    title: title,
    label: label,
    initial: initial,
    keyboardType: TextInputType.number,
    check: (v) => readCount(v) == null ? 'Enter a number, only digits' : null,
  );
  return text == null ? null : readCount(text);
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.obscure,
    required this.ok,
    this.keyboardType,
    this.check,
  });

  final String title;
  final String label;
  final String initial;
  final bool obscure;
  final String ok;
  final TextInputType? keyboardType;
  final String? Function(String text)? check;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _field = TextEditingController(text: widget.initial);
  String? _problem;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _done() {
    final problem = widget.check?.call(_field.text);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.of(context).pop(_field.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const Key('gp-prompt-field'),
      controller: _field,
      autofocus: true,
      obscureText: widget.obscure,
      keyboardType: widget.keyboardType,
      decoration: InputDecoration(
        labelText: widget.label,
        errorText: _problem,
        errorMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
      onChanged: (_) {
        if (_problem != null) setState(() => _problem = null);
      },
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('gp-prompt-ok'),
        onPressed: _done,
        child: Text(widget.ok),
      ),
    ],
  );
}
