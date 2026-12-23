// URL helpers shared by the browser bar and the link interception.

/// Schemes that are never browsable pages. Inputs starting with one of
/// these are rejected — NOT glued into a fake `http://` URL (the old
/// behavior turned `mailto:x@y` into `http://mailto:x@y`).
const Set<String> _foreignSchemes = {
  'mailto',
  'tel',
  'ftp',
  'file',
  'data',
  'javascript',
  'ws',
  'wss',
  'ssh',
  'git',
  'intent',
  'market',
  'sms',
};

/// Normalizes a user-typed address into an http(s) URL, or returns null
/// when it can't be one (e.g. an empty string).
///
/// Accepts `example.com`, `example.com/path`, `example.com:8080`,
/// `http://…`, `https://…`.
String? normalizeUrl(String input) {
  var value = input.trim();
  if (value.isEmpty) return null;
  final lower = value.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    // Any foo:// scheme (ftp://, myapp://…) is not a browsable page.
    if (value.contains('://')) return null;
    // Colon schemes WITHOUT // (mailto:x@y, tel:+123) too — but only the
    // known ones, so `host:port` inputs keep working.
    final colon = value.indexOf(':');
    if (colon > 0 &&
        _foreignSchemes.contains(value.substring(0, colon).toLowerCase())) {
      return null;
    }
    value = 'http://$value';
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      uri.host.contains(' ') ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return uri.toString();
}

/// True when [target] is an http(s) link to a DIFFERENT origin than
/// [currentOrigin]. Non-http schemes (mailto:, tel:…) are never
/// intercepted — the webview keeps its default behavior for them.
bool isExternalUrl(Uri currentOrigin, Uri target) {
  if (target.scheme != 'http' && target.scheme != 'https') return false;
  return target.scheme != currentOrigin.scheme ||
      target.host != currentOrigin.host ||
      target.port != currentOrigin.port;
}

/// Display name for a bookmark of [url] (the host, without www).
String displayNameForUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return url;
  return uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;
}
