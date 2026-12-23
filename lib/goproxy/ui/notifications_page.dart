import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

/// GoProxy → More → Notifications: what GoProxy reported since it started
/// (the web UI's bell), new ones as they come.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with GpPageLoad<NotificationsPage>, GpWhileShown, GpLivePage {
  List<GpNotification>? _all;
  StreamSubscription<void>? _news;

  GoProxyController get _gp => widget.controller;

  @override
  GoProxyController get liveController => _gp;

  @override
  void initState() {
    super.initState();
    _news = _gp.notifications.listen((_) => _load());
  }

  @override
  void dispose() {
    _news?.cancel();
    super.dispose();
  }

  // Also for a GoProxy without live events.
  @override
  List<GpRead> get reads => [(every: const Duration(seconds: 60), read: _load)];

  Future<void> _load() =>
      loadPage(_gp.api.notifications, (all) => _all = all, empty: _all == null);

  @override
  Widget build(BuildContext context) {
    final all = _all;
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: all == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: all.isEmpty ? 1 : all.length,
                itemBuilder: (context, i) => all.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Nothing was reported since GoProxy started.',
                        ),
                      )
                    : _row(context, all[i]),
              ),
            ),
    );
  }

  Widget _row(BuildContext context, GpNotification n) {
    final theme = Theme.of(context);
    final (icon, color) = switch (n.severity) {
      'error' => (Icons.error_outline_rounded, theme.colorScheme.error),
      'warn' => (Icons.warning_amber_rounded, Colors.amber.shade700),
      _ => (Icons.info_outline_rounded, theme.colorScheme.primary),
    };
    return ListTile(
      leading: Icon(icon, color: gpTextColor(context, color)),
      title: Text(n.title.isEmpty ? n.message : n.title),
      subtitle: n.title.isEmpty || n.message.isEmpty ? null : Text(n.message),
      trailing: n.time == null
          ? null
          : Text(fmtAgo(n.time!), style: theme.textTheme.labelSmall),
    );
  }
}
