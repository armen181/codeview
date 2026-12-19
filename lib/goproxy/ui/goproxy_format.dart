import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';

String _span(Duration d) {
  if (d.inDays >= 1) return '${d.inDays}d';
  if (d.inHours >= 1) {
    final m = d.inMinutes % 60;
    return m == 0 ? '${d.inHours}h' : '${d.inHours}h ${m}m';
  }
  return '${d.inMinutes < 1 ? 1 : d.inMinutes}m';
}

/// "in 2h 10m" until [t]; "now" once it has passed.
String fmtUntil(DateTime t, [DateTime? now]) {
  final d = t.difference(now ?? DateTime.now().toUtc());
  return d.isNegative ? 'now' : 'in ${_span(d)}';
}

/// "5 min ago", "3 h ago", "3 d ago", "just now".
String fmtAgo(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now().toUtc()).difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

String fmtCount(num n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 10000) return '${(n / 1000).toStringAsFixed(1)}k';
  return n.round().toString();
}

String fmtUsd(double v) => '\$${v.toStringAsFixed(2)}';

/// Green → amber → red as a quota fills up.
Color quotaColor(double percent, ColorScheme scheme) {
  if (percent >= 90) return scheme.error;
  if (percent >= 70) return Colors.amber.shade600;
  return Colors.green.shade500;
}

/// Asks GoProxy's admin password for a step that needs its web login.
/// "Remember on this phone" (on by default) keeps it, encrypted, so the
/// steps that need it (terminal, Remote-PC changes, …) stop asking.
Future<GoProxyPassword?> askGoProxyAdminPassword(
  BuildContext context, {
  required String username,
  String action = 'Import',
}) async {
  final field = TextEditingController();
  var remember = true;
  GoProxyPassword answer() => GoProxyPassword(field.text, remember: remember);
  final result = await showDialog<GoProxyPassword>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('GoProxy admin password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('This step needs GoProxy\'s web login.'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('goproxy-admin-password'),
              controller: field,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Password for $username',
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => Navigator.of(context).pop(answer()),
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              key: const Key('goproxy-admin-password-remember'),
              value: remember,
              onChanged: (v) => setState(() => remember = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: const Text('Remember on this phone'),
              subtitle: const Text(
                'Encrypted; forget it in Settings → GoProxy',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('goproxy-admin-password-ok'),
            onPressed: () => Navigator.of(context).pop(answer()),
            child: Text(action),
          ),
        ],
      ),
    ),
  );
  // Not disposed: the dialog's exit animation still shows the field.
  return result;
}
