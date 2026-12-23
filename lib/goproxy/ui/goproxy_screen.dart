import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/accounts_page.dart';
import 'package:codeview/goproxy/ui/admin_pages.dart';
import 'package:codeview/goproxy/ui/goproxy_shown.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';
import 'package:codeview/goproxy/ui/models_page.dart';
import 'package:codeview/goproxy/ui/notifications_page.dart';
import 'package:codeview/goproxy/ui/overview_tab.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';
import 'package:codeview/goproxy/ui/requests_page.dart';
import 'package:codeview/goproxy/ui/routing_page.dart';
import 'package:codeview/goproxy/ui/sessions_tab.dart';
import 'package:codeview/goproxy/ui/settings_page.dart';
import 'package:codeview/goproxy/ui/stats_tab.dart';

/// The GoProxy app inside codeview (drawer → GoProxy), laid out like
/// GoProxy's own phone web UI: Overview, Stats, Sessions, PCs and More
/// (Accounts, Routing, Models, Settings, Request log, sign-ins, MCP, log).
class GoProxyScreen extends StatefulWidget {
  const GoProxyScreen({
    super.key,
    required this.controller,
    required this.onOpenPc,
    this.onImportPcs,
    this.onRefreshPc,
    this.onTerminalAsServer,
    this.onOpenDsh,
    this.onOpenWebUi,
    this.onOpenUrl,
  });

  final GoProxyController controller;

  /// Opens a Remote PC's opencode web UI in codeview.
  final Future<void> Function(GpMachine machine) onOpenPc;

  /// Lets the user choose which PCs' web UIs and terminals become servers.
  final Future<String?> Function()? onImportPcs;

  /// See [PcPage.onRefreshPc].
  final Future<String?> Function(GpMachine machine)? onRefreshPc;
  final TerminalAsServer? onTerminalAsServer;

  /// Opens a PC's DSH web UI in codeview (importing it first when needed).
  final Future<void> Function(GpMachine machine)? onOpenDsh;

  /// Opens GoProxy's own web UI as a codeview tab.
  final VoidCallback? onOpenWebUi;

  /// Opens any link (Open-Design activation page) as a codeview tab.
  final ValueChanged<String>? onOpenUrl;

  @override
  State<GoProxyScreen> createState() => _GoProxyScreenState();
}

class _GoProxyScreenState extends State<GoProxyScreen>
    with GpWhileShown, GpLivePage {
  int _tab = 0;
  StreamSubscription<String>? _notices;

  GoProxyController get _gp => widget.controller;

  @override
  GoProxyController get liveController => _gp;

  @override
  void initState() {
    super.initState();
    _notices = _gp.notices.listen((text) {
      if (mounted) gpSnack(context, text);
    });
  }

  @override
  void dispose() {
    _notices?.cancel();
    super.dispose();
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: _gp,
          builder: (context, _) {
            final s = _gp.state;
            final (text, color) = _gp.refused
                ? ('Connect again in Settings', theme.colorScheme.error)
                : _gp.error != null
                ? ('Core unreachable', theme.colorScheme.error)
                : s == null
                ? ('Connecting…', theme.colorScheme.outline)
                : s.paused
                ? ('Routing paused', Colors.amber.shade700)
                : ('Proxy running :${s.proxyPort}', Colors.green.shade600);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('GoProxy'),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text,
                        key: const Key('goproxy-core-status'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _gp.live ? '· live' : '',
                      key: const Key('goproxy-live'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: gpTextColor(context, Colors.green.shade600),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        actions: [
          IconButton(
            tooltip: 'Re-check quotas',
            icon: const Icon(Icons.sync_rounded),
            onPressed: () async {
              final done = await gpCallDone(context, _gp.api.recheckQuotas);
              await _gp.refresh();
              if (done && context.mounted) {
                gpSnack(context, 'Quotas re-checked');
              }
            },
          ),
          if (widget.onOpenWebUi != null)
            IconButton(
              tooltip: 'Open GoProxy web UI',
              icon: const Icon(Icons.open_in_browser_rounded),
              onPressed: widget.onOpenWebUi,
            ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          for (final (i, tab) in [
            OverviewTab(controller: _gp),
            StatsTab(controller: _gp),
            SessionsTab(controller: _gp),
            PcListTab(
              controller: _gp,
              onOpenPc: widget.onOpenPc,
              onImportPcs: widget.onImportPcs,
              onRefreshPc: widget.onRefreshPc,
              onTerminalAsServer: widget.onTerminalAsServer,
              onOpenDsh: widget.onOpenDsh,
            ),
            _MoreTab(
              onOpen: _push,
              controller: _gp,
              onOpenUrl: widget.onOpenUrl,
              onOpenWebUi: widget.onOpenWebUi,
            ),
          ].indexed)
            // A closed tab neither moves nor reads (see GpWhileShown).
            TickerMode(enabled: i == _tab, child: tab),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: 'Overview',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights_rounded),
            label: 'Stats',
          ),
          NavigationDestination(
            icon: Icon(Icons.forum_outlined),
            selectedIcon: Icon(Icons.forum_rounded),
            label: 'Sessions',
          ),
          NavigationDestination(
            icon: Icon(Icons.computer_outlined),
            selectedIcon: Icon(Icons.computer_rounded),
            label: 'PCs',
          ),
          NavigationDestination(
            icon: Icon(Icons.more_horiz_rounded),
            label: 'More',
          ),
        ],
      ),
    );
  }
}

class _MoreTab extends StatelessWidget {
  const _MoreTab({
    required this.onOpen,
    required this.controller,
    this.onOpenUrl,
    this.onOpenWebUi,
  });

  final void Function(Widget page) onOpen;
  final GoProxyController controller;
  final ValueChanged<String>? onOpenUrl;
  final VoidCallback? onOpenWebUi;

  @override
  Widget build(BuildContext context) {
    final gp = controller;
    Widget item(
      String key,
      IconData icon,
      String title,
      String subtitle,
      Widget Function() page,
    ) => ListTile(
      key: Key('goproxy-more-$key'),
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => onOpen(page()),
    );
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        item(
          'accounts',
          Icons.account_balance_wallet_outlined,
          'Accounts',
          'Providers, groups, keys, VPN · API users',
          () => AccountsPage(controller: gp, onOpenUrl: onOpenUrl),
        ),
        item(
          'routing',
          Icons.alt_route_rounded,
          'Routing',
          'Who is next and why, order, exceptions, limits',
          () => RoutingPage(controller: gp),
        ),
        item(
          'models',
          Icons.view_list_rounded,
          'Models',
          'Prices, limits, who is next, Show in opencode',
          () => ModelsPage(controller: gp),
        ),
        item(
          'settings',
          Icons.settings_outlined,
          'Settings',
          'VPN, capture, opencode, tokens, backup…',
          () => GpSettingsPage(controller: gp),
        ),
        const Divider(),
        item(
          'notifications',
          Icons.notifications_outlined,
          'Notifications',
          'What GoProxy reported: quota, PCs, backups',
          () => NotificationsPage(controller: gp),
        ),
        item(
          'requests',
          Icons.receipt_long_outlined,
          'Request log',
          'Newest requests · inspect · replay',
          () => RequestLogPage(controller: gp),
        ),
        item(
          'signins',
          Icons.how_to_reg_outlined,
          'opencode sign-ins',
          'Approve or deny waiting sign-ins',
          () => SigninsPage(controller: gp),
        ),
        item(
          'mcp',
          Icons.smart_toy_outlined,
          'AI access to Remote PCs',
          'MCP server and keys',
          () => McpPage(controller: gp),
        ),
        item(
          'log',
          Icons.article_outlined,
          'Daemon log',
          'GoProxy\'s own log',
          () => LogsPage(controller: gp),
        ),
        if (onOpenWebUi != null)
          ListTile(
            leading: const Icon(Icons.open_in_browser_rounded),
            title: const Text('Open GoProxy web UI'),
            subtitle: const Text('In a codeview tab'),
            onTap: onOpenWebUi,
          ),
      ],
    );
  }
}
