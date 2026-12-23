import 'package:codeview/models/server.dart';

/// Which server of the list an address belongs to.
///
/// Several servers can share one host and port (behind GoProxy, or a path
/// per app): the one whose path fits best wins, then [preferId] (the shown
/// one), then the first. Null: none; temporary tabs and terminals (which
/// have GoProxy's address) do not count.
Server? serverForUrl(List<Server> servers, Uri url, {String? preferId}) {
  Server? best;
  var bestLength = -1;
  for (final server in servers) {
    if (server.temporary || server.type == ServerType.terminal) continue;
    final home = Uri.tryParse(server.url);
    if (home == null || !_sameOrigin(home, url)) continue;
    final path = _folder(home.path);
    if (!_folder(url.path).startsWith(path)) continue;
    if (path.length > bestLength ||
        (path.length == bestLength && server.id == preferId)) {
      best = server;
      bestLength = path.length;
    }
  }
  return best;
}

/// [url] is just the address of [server], nothing deeper in it.
bool isServerAddress(Server server, Uri url) {
  final home = Uri.tryParse(server.url);
  return home != null &&
      _sameOrigin(home, url) &&
      _folder(home.path) == _folder(url.path) &&
      home.query == url.query &&
      home.fragment == url.fragment;
}

bool _sameOrigin(Uri a, Uri b) =>
    a.scheme == b.scheme && a.host == b.host && a.port == b.port;

String _folder(String path) => path.endsWith('/') ? path : '$path/';
