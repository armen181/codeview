/// GoProxy's default listeners: admin API + web UI, and the proxy.
const int kGoProxyAdminPort = 4881;
const int kGoProxyProxyPort = 4880;

/// The two base URLs derived from what the user typed.
class GoProxyAddress {
  const GoProxyAddress({required this.adminUrl, required this.proxyUrl});

  final String adminUrl;
  final String proxyUrl;
}

/// Parses `192.168.1.20`, `box.lan:4880`, `http://host:4881/…` into the
/// admin and proxy URLs: http by default; port 4880 typed → admin is
/// 4881; any other (or no) port is the admin port and the proxy keeps
/// 4880. Paths are dropped. Null when it is not an http(s) address.
GoProxyAddress? parseGoProxyAddress(String input) {
  var value = input.trim();
  if (value.isEmpty) return null;
  if (!value.contains('://')) value = 'http://$value';
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  final typedPort = uri.hasPort ? uri.port : null;
  final adminPort = typedPort == null || typedPort == kGoProxyProxyPort
      ? kGoProxyAdminPort
      : typedPort;
  String url(int port) =>
      Uri(scheme: uri.scheme, host: uri.host, port: port).toString();
  return GoProxyAddress(
    adminUrl: url(adminPort),
    proxyUrl: url(kGoProxyProxyPort),
  );
}
