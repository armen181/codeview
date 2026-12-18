import 'package:codeview/goproxy/goproxy_address.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';

/// Result of [connectGoProxy].
class GoProxyConnectResult {
  const GoProxyConnectResult({
    required this.connection,
    required this.sessionToken,
  });

  /// What is stored: addresses + codeview's own device token.
  final GoProxyConnection connection;

  /// The 24-hour web session from this login — kept in MEMORY only, for
  /// the steps right after that need a web login (importing the PCs'
  /// opencode web UIs, creating the AI-editing API user).
  final String sessionToken;
}

/// One-time connect: log in with the admin password, mint a device token
/// named [deviceName] for codeview, and return both. The password itself
/// is never stored.
Future<GoProxyConnectResult> connectGoProxy({
  required String address,
  required String username,
  required String password,
  required String deviceName,
}) async {
  final parsed = parseGoProxyAddress(address);
  if (parsed == null) {
    throw const GoProxyException(
      0,
      'Enter the GoProxy address, e.g. 192.168.1.20',
    );
  }
  final user = username.trim().isEmpty ? 'admin' : username.trim();
  final login = await GoProxyClient(
    adminUrl: parsed.adminUrl,
  ).login(user, password);
  if (login.mustChangePassword) {
    throw const GoProxyException(
      403,
      'GoProxy asks you to change its first-start password. Open its web UI '
      'once, change it, then connect again.',
    );
  }
  final session = GoProxyClient(adminUrl: parsed.adminUrl, token: login.token);
  final device = await session.createDeviceToken(deviceName);
  return GoProxyConnectResult(
    connection: GoProxyConnection(
      adminUrl: parsed.adminUrl,
      proxyUrl: parsed.proxyUrl,
      deviceToken: device.token,
      deviceTokenId: device.id,
      username: user,
    ),
    sessionToken: login.token,
  );
}
