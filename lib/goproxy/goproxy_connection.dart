/// How codeview reaches the user's GoProxy (see the design doc
/// docs/superpowers/specs/2026-12-18-goproxy-integration-design.md).
///
/// Only the addresses and codeview's OWN device token are stored — never
/// the admin password (it is asked for the few steps that need a web
/// login, used once and forgotten).
class GoProxyConnection {
  const GoProxyConnection({
    required this.adminUrl,
    required this.proxyUrl,
    required this.deviceToken,
    this.deviceTokenId = '',
    this.username = 'admin',
  });

  const GoProxyConnection.none()
    : adminUrl = '',
      proxyUrl = '',
      deviceToken = '',
      deviceTokenId = '',
      username = 'admin';

  /// Admin API + web UI, e.g. `http://192.168.1.20:4881`.
  final String adminUrl;

  /// Proxy listener (OpenAI-compatible), e.g. `http://192.168.1.20:4880`.
  final String proxyUrl;

  /// codeview's device token (`gpx_…`): monitoring and the safe writes.
  final String deviceToken;

  /// Its id, so Disconnect can revoke it.
  final String deviceTokenId;

  /// GoProxy's admin user name (not a secret) — prefilled when a step needs
  /// the admin password again.
  final String username;

  bool get isConfigured => adminUrl.isNotEmpty && deviceToken.isNotEmpty;
}
