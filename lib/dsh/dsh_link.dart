/// DeepSeek Harness (DSH) login links.
///
/// `dsh --profile web` prints its login link
/// (`http://ADDRESS:PORT/?token=LAUNCH_TOKEN`). Opening it once gives the browser a 30-day cookie bound to that
/// exact host:port (DSH's `BrowserAuth`); the token changes at every start
/// of the web UI. codeview never stores the token: a link is only loaded.
///
/// A DSH that answers only on the PC itself opens through GoProxy:
/// `http://GOPROXY:PORT/pc/ID/dsh/?gp_ticket=…`, good once and for a minute.
library;

final _throughGoProxy = RegExp(r'^/pc/[^/]+/dsh/?$');

/// The login link in [text], or null when it is not one: http(s), a host,
/// and exactly one non-empty `token` (or GoProxy's `gp_ticket`).
Uri? parseDshLoginLink(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  if (uri.host.isEmpty) return null;
  final query = uri.queryParametersAll;
  final tokens = [...?query['token'], ...?query['gp_ticket']];
  if (tokens.length != 1 || tokens.single.isEmpty) return null;
  return uri;
}

/// `scheme://host:port/` of [link]: the address a DSH server keeps (the
/// cookie is bound to host:port, so the port is always written). Through
/// GoProxy the PC's path stays.
String dshServerBase(Uri link) {
  final host = link.host.contains(':') ? '[${link.host}]' : link.host;
  final path = !_throughGoProxy.hasMatch(link.path)
      ? '/'
      : link.path.endsWith('/')
      ? link.path
      : '${link.path}/';
  return '${link.scheme}://$host:${link.port}$path';
}

/// Whether the DSH server at [serverUrl] is reached through GoProxy.
bool isDshThroughGoProxy(String serverUrl) =>
    _throughGoProxy.hasMatch(Uri.tryParse(serverUrl.trim())?.path ?? '');

/// Whether [serverUrl] and [link] are the same scheme, host and port (and
/// the same PC of GoProxy) — the cookie the link sets then works for the
/// server's address.
bool sameDshOrigin(String serverUrl, Uri link) {
  final server = Uri.tryParse(serverUrl.trim());
  if (server == null) return false;
  return dshServerBase(server) == dshServerBase(link);
}
