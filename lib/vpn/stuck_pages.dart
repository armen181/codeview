import 'dart:io';

/// What one server page is doing, for [StuckPagesCheck].
class PageLoadStatus {
  const PageLoadStatus({required this.url, required this.waiting});

  /// The server's address.
  final Uri url;

  /// The page asked its server for something and got no answer at all yet
  /// (not loaded, not failed, not waiting for the user to log in).
  final bool waiting;
}

/// Whether [url]'s server answers (its port accepts a connection).
typedef ServerProbe = Future<bool> Function(Uri url);

/// Decides whether codeview must restart to clear webview connections that
/// are stuck after the VPN came up.
///
/// While the tunnel is down, a page's requests to a PC that is only
/// reachable through it go out over the phone's other network, get no
/// answer and keep retrying for ~130 s (Android: 6 SYN retries + 4 linear).
/// The webview allows 6 connections per server and does not see the VPN
/// coming back as a network change, so it keeps them: once they hold all
/// 6, every request to that server — even of a brand-new page — waits for
/// them, and then fails with "connection timed out". Only a new process
/// drops them.
///
/// So: within [window] of pages having run without the tunnel, a page that
/// still waits on a server that answers a direct connection (outside the
/// webview) means stuck connections → restart; never twice within
/// [restartGap].
class StuckPagesCheck {
  StuckPagesCheck({
    required this.probe,
    DateTime Function()? now,
    this.window = const Duration(minutes: 3),
    this.restartGap = const Duration(minutes: 10),
  }) : _now = now ?? DateTime.now;

  final ServerProbe probe;
  final Duration window;
  final Duration restartGap;
  final DateTime Function() _now;

  DateTime? _ranWithoutTunnelAt;

  /// Server pages were live while the tunnel was down: their connection
  /// attempts may still hold the webview's connections.
  void pagesRanWithoutTunnel() => _ranWithoutTunnelAt = _now();

  /// Whether stuck connections are possible at all right now.
  bool get mayBeStuck {
    final at = _ranWithoutTunnelAt;
    return at != null && _now().difference(at) <= window;
  }

  /// True when codeview should restart: some page still [waiting] on a
  /// server that does answer directly. [lastRestart]: the last such
  /// restart (no loop).
  Future<bool> shouldRestart(
    Iterable<PageLoadStatus> pages, {
    DateTime? lastRestart,
  }) async {
    if (!mayBeStuck) return false;
    if (lastRestart != null && _now().difference(lastRestart) < restartGap) {
      return false;
    }
    for (final page in pages) {
      if (page.waiting && await probe(page.url)) return true;
    }
    return false;
  }
}

/// Connects to [url]'s host and port directly (dart:io, not the webview):
/// true when it accepts within [timeout].
Future<bool> probeServer(
  Uri url, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  try {
    final socket = await Socket.connect(url.host, url.port, timeout: timeout);
    socket.destroy();
    return true;
  } catch (_) {
    return false;
  }
}
