import 'package:flutter/material.dart';

import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/server_icon.dart';

/// Shown over a DSH page when the automatic sign-in could not happen: the
/// reason, a field for DSH's own login link (for a DSH that is not in
/// GoProxy, or GoProxy is down), Try again, and — when it helps — a way
/// to GoProxy. A pasted link must be for this server's address (DSH's
/// cookie is bound to host:port).
class DshSignInView extends StatefulWidget {
  const DshSignInView({
    super.key,
    required this.notice,
    required this.server,
    required this.onLink,
    required this.onRetry,
    this.onOpenGoProxy,
  });

  final DshNotice notice;
  final Server server;
  final ValueChanged<Uri> onLink;
  final VoidCallback onRetry;
  final VoidCallback? onOpenGoProxy;

  @override
  State<DshSignInView> createState() => _DshSignInViewState();
}

class _DshSignInViewState extends State<DshSignInView> {
  final _link = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _submit() {
    final link = parseDshLoginLink(_link.text);
    if (link == null) {
      setState(
        () => _error = "That's not a DSH login link (http://…/?token=…).",
      );
      return;
    }
    if (!sameDshOrigin(widget.server.url, link)) {
      setState(() => _error = 'That link is for another address.');
      return;
    }
    setState(() => _error = null);
    _link.clear();
    widget.onLink(link);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final goProxy = widget.notice.offerGoProxy ? widget.onOpenGoProxy : null;
    return Material(
      color: theme.colorScheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(
                  child: ServerIcon.ofType(ServerType.dsh, size: 56),
                ),
                const SizedBox(height: 12),
                Text(
                  'Sign in to DSH',
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  widget.notice.message,
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const Key('dsh-sign-in-link'),
                  controller: _link,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: "DSH's login link",
                    hintText: 'http://…:3080/?token=…',
                    errorText: _error,
                    errorMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton(
                      key: const Key('dsh-sign-in-submit'),
                      onPressed: _submit,
                      child: const Text('Sign in'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('dsh-sign-in-retry'),
                      onPressed: widget.onRetry,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                    if (goProxy != null)
                      TextButton(
                        key: const Key('dsh-sign-in-goproxy'),
                        onPressed: goProxy,
                        child: const Text('Open GoProxy'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
