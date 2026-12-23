import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/vpn/vpn_controller.dart';

/// The start page while there is no server: every way to get one.
class StartView extends StatelessWidget {
  const StartView({
    super.key,
    required this.onAdd,
    required this.onGoProxy,
    required this.onVpn,
    required this.onSettings,
  });

  final VoidCallback onAdd;
  final VoidCallback onGoProxy;
  final VoidCallback onVpn;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.public, size: 64, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text(
                  'No servers yet',
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Add an opencode, DSH or VS Code web UI to start browsing. '
                  'With GoProxy, codeview takes over all your PCs at once.',
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: const Text('Add server'),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: onGoProxy,
                  icon: const Icon(Icons.hub_rounded),
                  label: const Text('Import from GoProxy'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: onVpn,
                  icon: const Icon(Icons.vpn_lock_outlined),
                  label: const Text('Set up a VPN'),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: onSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Settings'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown once, over the first server's page: the swipes have no button that
/// would give them away.
class GestureHint extends StatelessWidget {
  const GestureHint({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Icon(icon, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return Card(
      key: const Key('gesture-hint'),
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Two swipes to know', style: theme.textTheme.titleMedium),
            line(
              Icons.menu_open,
              'Swipe right near the top: the menu with your servers.',
            ),
            line(
              Icons.swap_horiz,
              'Swipe left or right at the bottom: the next server.',
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onDone, child: const Text('Got it')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Top-center pill with the active server's name after a change. Null hides
/// it; it fades in, out, and from one name to the next.
class ServerNameBanner extends StatelessWidget {
  const ServerNameBanner({super.key, required this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = this.name;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: name == null
          ? const SizedBox.shrink()
          : Padding(
              key: ValueKey(name),
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Container(
                key: const Key('server-name-banner'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: scheme.inverseSurface,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onInverseSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
    );
  }
}

/// In place of the pages while the VPN connects: what is happening, and a
/// way out when it takes too long.
class VpnWaitingView extends StatefulWidget {
  const VpnWaitingView({
    super.key,
    required this.vpn,
    required this.retrying,
    required this.onSwitchOff,
  });

  final VpnController vpn;

  /// The connection was lost and is dialed again in a moment.
  final bool retrying;

  /// Switches the VPN off: the pages open without it.
  final VoidCallback onSwitchOff;

  /// From here on it says that this is not the usual wait.
  static const Duration slowAfter = Duration(seconds: 12);

  @override
  State<VpnWaitingView> createState() => _VpnWaitingViewState();
}

class _VpnWaitingViewState extends State<VpnWaitingView> {
  bool _slow = false;
  late final Timer _slowTimer = Timer(VpnWaitingView.slowAfter, () {
    if (mounted) setState(() => _slow = true);
  });

  @override
  void initState() {
    super.initState();
    _slowTimer; // started with the view
  }

  @override
  void dispose() {
    _slowTimer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (title, text) = switch (widget.vpn.state) {
      _ when widget.vpn.waitingForPermission => (
        'Android asks about the VPN',
        'Allow codeview to connect it.',
      ),
      _ when widget.retrying => (
        'VPN connection lost',
        'Connecting again in a moment…',
      ),
      VpnConnectionState.connected => ('VPN connected', 'Opening your pages…'),
      _ when _slow => (
        'Connecting the VPN…',
        'This takes longer than usual. Is the phone online, and the VPN '
            'server switched on?',
      ),
      _ => ('Connecting the VPN…', 'Your pages open once it is up.'),
    };
    return ColoredBox(
      key: const Key('vpn-waiting-view'),
      color: scheme.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 72,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (!MediaQuery.disableAnimationsOf(context))
                        const SizedBox.square(
                          dimension: 72,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        ),
                      Icon(Icons.vpn_lock, size: 32, color: scheme.primary),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                TextButton(
                  key: const Key('vpn-waiting-off'),
                  onPressed: widget.onSwitchOff,
                  child: const Text('Continue without VPN'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The VPN's status pill, top left. After a failure a tap says why and
/// offers what helps.
class VpnPill extends StatelessWidget {
  const VpnPill({
    super.key,
    required this.vpn,
    required this.onTap,
    this.retrying = false,
  });

  final VpnController vpn;
  final VoidCallback onTap;

  /// True while a reconnect attempt is scheduled after a drop.
  final bool retrying;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: vpn,
      builder: (context, _) {
        final (label, color) = switch (vpn.state) {
          VpnConnectionState.connected => ('VPN on', Colors.green),
          _ when vpn.reconnecting => ('VPN reconnects…', Colors.amber),
          VpnConnectionState.connecting ||
          VpnConnectionState.disconnecting => ('VPN…', Colors.amber),
          _ when retrying => ('VPN retry…', Colors.amber),
          VpnConnectionState.error => ('VPN error', scheme.error),
          VpnConnectionState.disconnected => ('VPN off', scheme.outline),
        };
        return Material(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    key: const Key('vpn-indicator'),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// In place of a server page while the tunnel is down and the PC does not
/// answer directly (or is being checked): no webview, so no requests that
/// would get stuck.
class ServerUnreachableView extends StatelessWidget {
  const ServerUnreachableView({
    super.key,
    required this.server,
    required this.checking,
    required this.onRetry,
    this.onVpnOn,
  });

  final Server server;
  final bool checking;
  final VoidCallback onRetry;

  /// Null when the VPN is already switched on.
  final VoidCallback? onVpnOn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = Uri.tryParse(server.url);
    final address = url == null ? server.url : '${url.host}:${url.port}';
    return ColoredBox(
      key: Key('server-unreachable-${server.id}'),
      color: theme.colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (checking)
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              else
                Icon(
                  Icons.vpn_lock_rounded,
                  size: 40,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              const SizedBox(height: 16),
              Text(
                checking
                    ? 'Checking ${server.name}…'
                    : 'Can\'t reach ${server.name} without the VPN',
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                checking
                    ? address
                    : '$address does not answer on this network. The page '
                          'opens by itself once it does.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (!checking) ...[
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (onVpnOn != null)
                      FilledButton.icon(
                        onPressed: onVpnOn,
                        icon: const Icon(Icons.vpn_key_rounded),
                        label: const Text('Turn VPN on'),
                      ),
                    OutlinedButton(
                      onPressed: onRetry,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A PC's terminal while codeview is not connected to GoProxy.
class TerminalNeedsGoProxyView extends StatelessWidget {
  const TerminalNeedsGoProxyView({super.key, required this.onConnect});

  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.terminal_rounded,
                size: 40,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 16),
              Text(
                'This terminal comes through GoProxy',
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'codeview is not connected to it now.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onConnect,
                icon: const Icon(Icons.hub_rounded),
                label: const Text('Connect GoProxy'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
