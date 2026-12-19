/// DeepSeek Harness (DSH) login links.
///
/// `dsh --profile web` prints its login link
/// (`http://ADDRESS:PORT/?token=LAUNCH_TOKEN`). Opening it once gives the browser a 30-day cookie bound to that
/// exact host:port (DSH's `BrowserAuth`); the token changes at every start
/// of the web UI. codeview never stores the token: a link is only loaded.
library;

/// The login link in [text], or null when it is not one: http(s), a host,
/// and exactly one non-empty `token` query value.
Uri? parseDshLoginLink(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  if (uri.host.isEmpty) return null;
  final tokens = uri.queryParametersAll['token'] ?? const <String>[];
  if (tokens.length != 1 || tokens.single.isEmpty) return null;
  return uri;
}

/// `scheme://host:port/` of [link]: the address a DSH server keeps (the
/// cookie is bound to host:port, so the port is always written).
String dshServerBase(Uri link) {
  final host = link.host.contains(':') ? '[${link.host}]' : link.host;
  return '${link.scheme}://$host:${link.port}/';
}

/// Whether [serverUrl] and [link] are the same scheme, host and port —
/// the cookie the link sets then works for the server's address.
bool sameDshOrigin(String serverUrl, Uri link) {
  final server = Uri.tryParse(serverUrl.trim());
  if (server == null) return false;
  return server.scheme == link.scheme &&
      server.host.toLowerCase() == link.host.toLowerCase() &&
      server.port == link.port;
}
