import 'dart:async';

import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/models/server.dart';

/// Prefix of the ids of DSH servers imported from GoProxy's Remote PCs.
const String _importedDshPrefix = 'goproxy-dsh-';

/// Stable codeview id of the DSH server of GoProxy PC [machineId].
String importedDshServerId(String machineId) => '$_importedDshPrefix$machineId';

/// The GoProxy PC of an imported DSH server, or null (a DSH server the
/// user added by hand, or another type).
String? dshMachineIdOf(Server server) {
  if (server.type != ServerType.dsh) return null;
  if (!server.id.startsWith(_importedDshPrefix)) return null;
  final id = server.id.substring(_importedDshPrefix.length);
  return id.isEmpty ? null : id;
}

/// One hand-over of a login link to a page. Compared by identity: GoProxy
/// returns the same link until DSH restarts, and each hand-over must load.
class DshLink {
  DshLink(this.uri);

  final Uri uri;
}

/// What a DSH sign-in comes to.
sealed class DshSignInResult {
  const DshSignInResult();
}

/// Load [link] once in the server's webview. [serverUrl] is the address
/// the server must have for DSH's cookie (bound to host:port) to work —
/// the server's own, or the link's when the PC's address changed.
class DshSignInLoad extends DshSignInResult {
  const DshSignInLoad(this.link, this.serverUrl);

  final Uri link;
  final String serverUrl;
}

/// No link: tell the user [message]; they may paste DSH's login link or
/// try again. [offerGoProxy] adds a way to GoProxy (connect it, or start
/// DSH on the PC's page).
class DshNotice extends DshSignInResult {
  const DshNotice(this.message, {this.offerGoProxy = false});

  final String message;
  final bool offerGoProxy;
}

/// A fresh login link for [server], the DSH of GoProxy PC [pcId]: the PC's
/// own, or one through GoProxy when DSH answers only on the PC itself.
Future<String> fetchDshLink(
  GoProxyClient web,
  Server server,
  String pcId, {
  String? password,
}) async {
  if (!isDshThroughGoProxy(server.url)) {
    final link = await web.dshLogin(pcId, password: password);
    if (!isLoopbackHost(Uri.tryParse(link)?.host ?? '')) return link;
  }
  return web.dshOpen(pcId, password: password);
}

/// Turns DSH's "sign in" answer (a main-frame 401) into a login link from
/// GoProxy (`POST /api/machines/{id}/dsh/login` or `…/dsh/open`) or a notice. At most one
/// automatic attempt per server per minute: a second 401 right after one
/// means DSH refused it, and asking again would loop. Runs one at a time:
/// two DSH pages never send GoProxy two logins (a wrong remembered password
/// would count twice toward its lockout) or stack two prompts.
class DshSignIn {
  DshSignIn({
    required this._goProxyReady,
    required this._fetchLink,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final bool Function() _goProxyReady;

  /// The login link of the PC's DSH (null = the admin password prompt was
  /// cancelled); throws [GoProxyException].
  final Future<String?> Function(Server server, String machineId) _fetchLink;
  final DateTime Function() _now;

  static const Duration _gap = Duration(seconds: 60);
  final _lastAttempt = <String, DateTime>{};
  Future<void> _tail = Future.value();

  Future<DshSignInResult> run(Server server, {bool force = false}) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      await previous;
      return await _run(server, force: force);
    } finally {
      done.complete();
    }
  }

  Future<DshSignInResult> _run(Server server, {required bool force}) async {
    final pcId = dshMachineIdOf(server);
    if (pcId == null) {
      return const DshNotice(
        'Sign in to DSH: paste the login link DSH printed '
        '(http://…/?token=…).',
      );
    }
    if (!_goProxyReady()) {
      return const DshNotice(
        'Connect GoProxy in Settings to sign in to DSH automatically, '
        "or paste DSH's login link.",
        offerGoProxy: true,
      );
    }
    final now = _now();
    final last = _lastAttempt[server.id];
    if (!force && last != null && now.difference(last) < _gap) {
      return const DshNotice(
        "DSH did not accept the sign-in. Try again, or paste DSH's login "
        'link.',
      );
    }
    _lastAttempt[server.id] = now;
    final String? raw;
    try {
      raw = await _fetchLink(server, pcId);
    } on GoProxyException catch (e) {
      return switch (e.status) {
        // GoProxy says why: not installed or not running, PC unreachable,
        // no login link yet ("try again in a few seconds"), …
        409 => DshNotice(e.message, offerGoProxy: true),
        404 => const DshNotice(
          'GoProxy no longer has this PC. Import the Remote PCs again.',
          offerGoProxy: true,
        ),
        _ => DshNotice(e.message),
      };
    }
    if (raw == null) return const DshNotice('Sign-in cancelled.');
    final link = parseDshLoginLink(raw);
    if (link == null) {
      return const DshNotice("GoProxy sent a login link codeview can't use.");
    }
    return DshSignInLoad(
      link,
      sameDshOrigin(server.url, link) ? server.url : dshServerBase(link),
    );
  }
}
