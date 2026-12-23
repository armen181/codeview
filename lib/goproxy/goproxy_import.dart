import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/models/server.dart';

/// What importing GoProxy's Remote PCs does to codeview's server list.
class PcImportPlan {
  const PcImportPlan({
    required this.servers,
    required this.added,
    required this.updated,
    required this.unchanged,
    required this.skipped,
  });

  /// The complete new server list (existing order kept, new ones last).
  final List<Server> servers;
  final List<String> added;
  final List<String> updated;
  final List<String> unchanged;

  /// PC name → why it was not imported.
  final Map<String, String> skipped;

  String get summary {
    final parts = [
      if (added.isNotEmpty) 'added ${added.join(', ')}',
      if (updated.isNotEmpty) 'updated ${updated.join(', ')}',
      if (added.isEmpty && updated.isEmpty && unchanged.isNotEmpty)
        'already up to date',
      if (skipped.isNotEmpty)
        'skipped ${skipped.entries.map((e) => '${e.key} (${e.value})').join(', ')}',
    ];
    return parts.isEmpty ? 'No Remote PCs in GoProxy' : parts.join('; ');
  }
}

/// Stable codeview id of an imported PC.
String importedServerId(String machineId) => 'goproxy-$machineId';

String _norm(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return url.trim().toLowerCase();
  // Through GoProxy, PCs can share an address: the path tells them apart.
  if (isDshThroughGoProxy(url)) return dshServerBase(uri);
  return '${uri.scheme}://${uri.host.toLowerCase()}:${uri.port}';
}

String _whySkipped(GpMachine m) {
  if (!m.confirmed || m.hostKeyChanged) return 'host key not confirmed';
  if (m.checked == null) return 'never checked';
  if (!m.online) return 'offline';
  if (m.opencodeVersion.isEmpty) return 'opencode not installed';
  if (m.webUiHost != '0.0.0.0') return 'web UI not on the local network';
  return 'web UI not answering';
}

/// Merges [machines] into [existing]. Per PC, independently:
/// - its opencode web UI, when it can be opened, becomes (or updates) an
///   OpenCode server with its web UI [passwords] (machine id → password);
/// - its DSH web UI becomes (or updates) a DSH server `<PC name> · DSH`
///   (DSH signs in by itself, nothing stored): at the PC's address, or at
///   its address through GoProxy ([dshUrls]) when it answers only on the PC
///   itself. [dshProblems] says why GoProxy could not open one.
/// A server is matched by its import id first, then by type and address; a
/// match keeps its name, zoom and other settings — only the address (and
/// the opencode password) are refreshed.
PcImportPlan planPcImport({
  required List<Server> existing,
  required List<GpMachine> machines,
  required Map<String, String> passwords,
  Map<String, String> dshUrls = const {},
  Map<String, String> dshProblems = const {},
}) {
  final servers = [...existing];
  final added = <String>[], updated = <String>[], unchanged = <String>[];
  final skipped = <String, String>{};

  /// Adds [fresh], or refreshes the match's address/password.
  void merge(Server fresh) {
    var index = servers.indexWhere((s) => s.id == fresh.id);
    if (index < 0) {
      index = servers.indexWhere(
        (s) => s.type == fresh.type && _norm(s.url) == _norm(fresh.url),
      );
    }
    if (index < 0) {
      servers.add(fresh);
      added.add(fresh.name);
      return;
    }
    final current = servers[index];
    // A DSH server added by hand takes the import id: DSH signs in through
    // GoProxy only for servers that name their PC.
    final adopt = fresh.type == ServerType.dsh && current.id != fresh.id;
    if (!adopt &&
        _norm(current.url) == _norm(fresh.url) &&
        current.password == fresh.password) {
      unchanged.add(current.name);
      return;
    }
    final refreshed = current.copyWith(
      url: fresh.url,
      password: fresh.password,
    );
    servers[index] = adopt ? _withId(refreshed, fresh.id) : refreshed;
    updated.add(current.name);
  }

  for (final m in machines) {
    // opencode
    if (!m.webUiOpenable) {
      // A PC used only for DSH is not "skipped".
      if (!(m.dshInstalled && m.opencodeVersion.isEmpty)) {
        skipped[m.name] = _whySkipped(m);
      }
    } else {
      final password = passwords[m.id];
      if (password == null || password.isEmpty) {
        skipped[m.name] = 'no web UI password set';
      } else {
        merge(
          Server(
            id: importedServerId(m.id),
            name: m.name,
            url: m.webUiUrl,
            type: ServerType.opencode,
            password: password,
          ),
        );
      }
    }
    // DSH
    if (!m.dshInstalled) continue;
    final dshUrl = m.dshOpenable ? m.dshUrl : dshUrls[m.id];
    if (dshUrl != null) {
      merge(
        Server(
          id: importedDshServerId(m.id),
          name: '${m.name} · DSH',
          url: dshUrl,
          type: ServerType.dsh,
        ),
      );
    } else if (m.confirmed && m.online && m.checked != null) {
      skipped['${m.name} DSH'] = dshProblems[m.id] ?? 'DSH web UI not running';
    }
  }
  return PcImportPlan(
    servers: servers,
    added: added,
    updated: updated,
    unchanged: unchanged,
    skipped: skipped,
  );
}

Server _withId(Server s, String id) => Server(
  id: id,
  name: s.name,
  url: s.url,
  type: s.type,
  password: s.password,
  zoomPortrait: s.zoomPortrait,
  zoomLandscape: s.zoomLandscape,
  pcMode: s.pcMode,
  temporary: s.temporary,
);

/// Fetches the Remote PCs and the web UI password of every openable one
/// (needs a WEB session: [session] from the connect login, or a fresh
/// login), then plans the merge into [existing]: the list as it is then,
/// because asking the PCs takes seconds and the user may change it meanwhile.
Future<PcImportPlan> importGoProxyPcs({
  required GoProxyClient session,
  required List<Server> Function() existing,
  String? adminPassword,
}) async {
  final machines = await session.machines();
  final passwords = <String, String>{};
  for (final m in machines.where((m) => m.webUiOpenable)) {
    final password = await session.webUiPassword(
      m.id,
      adminPassword: adminPassword,
    );
    if (password != null) passwords[m.id] = password;
  }
  final dshUrls = <String, String>{}, dshProblems = <String, String>{};
  for (final m in machines.where((m) => m.dshThroughGoProxy)) {
    try {
      final link = await session.dshOpen(m.id, password: adminPassword);
      dshUrls[m.id] = dshServerBase(Uri.parse(link));
    } on GoProxyException catch (e) {
      if (e.status == 401) rethrow; // the caller asks for the password
      dshProblems[m.id] = e.status == 404
          ? 'DSH only on the PC itself; update GoProxy to open it here'
          : e.message;
    }
  }
  return planPcImport(
    existing: existing(),
    machines: machines,
    passwords: passwords,
    dshUrls: dshUrls,
    dshProblems: dshProblems,
  );
}
