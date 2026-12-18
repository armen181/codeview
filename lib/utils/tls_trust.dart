import 'dart:io';

/// When an HTTPS certificate that fails normal validation (self-signed,
/// expired, wrong host, unknown CA) may still be accepted.
///
/// LAN servers (code-server, opencode, Ollama/LM Studio/vLLM) commonly
/// self-sign, so the app tolerates that — but ONLY on private networks or
/// for the exact host of a server the user configured. Public hosts (cloud
/// AI providers, links opened in temporary tabs) keep full certificate
/// checks: there an invalid certificate means interception, and API keys
/// and passwords would travel to whoever presented it.

/// Name suffixes used for hosts on a home/office network.
const List<String> _lanSuffixes = [
  '.local',
  '.lan',
  '.home',
  '.internal',
  '.home.arpa',
  '.localdomain',
];

/// True for loopback, RFC 1918, link-local, CGNAT/Tailscale (100.64/10),
/// IPv6 loopback/ULA/link-local addresses, `localhost`, single-label names
/// and LAN-only suffixes ([_lanSuffixes]).
bool isPrivateNetworkHost(String host) {
  var h = host.trim().toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  if (h.isEmpty) return false;
  final address = InternetAddress.tryParse(h);
  if (address != null) return _isPrivateAddress(address);
  if (h == 'localhost') return true;
  if (!h.contains('.')) return true; // single-label LAN name (e.g. "nas")
  return _lanSuffixes.any(h.endsWith);
}

bool _isPrivateAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        b[0] == 127 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  return address.isLoopback ||
      (b[0] & 0xfe) == 0xfc || // fc00::/7 unique local
      (b[0] == 0xfe && (b[1] & 0xc0) == 0x80); // fe80::/10 link-local
}

/// Whether an untrusted certificate presented by [host] may be accepted:
/// always on private networks, otherwise only when [host] is exactly the
/// [configuredHost] of a server the user set up (case-insensitive).
bool allowUntrustedCertificate({required String host, String? configuredHost}) {
  if (isPrivateNetworkHost(host)) return true;
  return configuredHost != null &&
      configuredHost.isNotEmpty &&
      host.toLowerCase() == configuredHost.toLowerCase();
}
