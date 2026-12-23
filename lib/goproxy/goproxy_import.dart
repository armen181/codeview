import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/terminal_server.dart';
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
    return parts.isEmpty ? 'Nothing imported' : parts.join('; ');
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

/// What of a Remote PC can be a server of codeview.
enum PcImportKind { opencode, dsh, terminal }

/// One thing of [machine] to import.
class PcImportItem {
  const PcImportItem({
    required this.machine,
    required this.kind,
    this.problem = '',
    this.present = false,
  });

  final GpMachine machine;
  final PcImportKind kind;

  /// Why it cannot be imported now ('' = it can).
  final String problem;

  /// codeview has it already.
  final bool present;

  /// Its id in codeview when it is imported.
  String get serverId => switch (kind) {
    PcImportKind.opencode => importedServerId(machine.id),
    PcImportKind.dsh => importedDshServerId(machine.id),
    PcImportKind.terminal => terminalServerId(machine.id),
  };

  /// Importing it takes GoProxy's web login: for opencode's password, or for
  /// a DSH only GoProxy reaches.
  bool get needsWeb => switch (kind) {
    PcImportKind.opencode => true,
    PcImportKind.dsh => !machine.dshOpenable,
    PcImportKind.terminal => false,
  };
}

/// Why nothing of [m] can be imported now ('' = it can).
String pcImportProblem(GpMachine m) {
  if (!m.confirmed || m.hostKeyChanged) return 'host key not confirmed';
  if (m.checked == null) return 'never checked';
  return m.online ? '' : 'offline';
}

/// Whether [s] is what [fresh] would become, although it has another id: it
/// was added by hand at that address. One of another PC is not: the two may
/// have swapped their addresses. Neither is any terminal: all of them have
/// GoProxy's address.
bool _addedByHand(Server s, ServerType type, String url) =>
    type != ServerType.terminal &&
    s.type == type &&
    !isImportedServer(s) &&
    _norm(s.url) == _norm(url);

/// Whether [s] belongs to one of GoProxy's PCs ([importedServerId] and its
/// like).
bool isImportedServer(Server s) => s.id.startsWith('goproxy-');

/// What [machines] offer, in their order; nothing for a PC with a
/// [pcImportProblem]. [existing] says what codeview has.
List<PcImportItem> pcImportItems(
  List<GpMachine> machines,
  List<Server> existing,
) {
  bool present(String id, [ServerType? type, String url = '']) => existing.any(
    (s) => s.id == id || type != null && _addedByHand(s, type, url),
  );
  return [
    for (final m in machines)
      if (pcImportProblem(m).isEmpty) ...[
        if (m.opencodeVersion.isNotEmpty || m.webUiOpenable)
          PcImportItem(
            machine: m,
            kind: PcImportKind.opencode,
            problem: m.webUiOpenable
                ? ''
                : m.webUiHost != '0.0.0.0'
                ? 'web UI not on the local network'
                : 'web UI not answering',
            present: present(
              importedServerId(m.id),
              ServerType.opencode,
              m.webUiUrl,
            ),
          ),
        if (m.dshInstalled)
          PcImportItem(
            machine: m,
            kind: PcImportKind.dsh,
            problem: m.dshRunning ? '' : 'web UI not running',
            present: present(
              importedDshServerId(m.id),
              m.dshOpenable ? ServerType.dsh : null,
              m.dshUrl,
            ),
          ),
        PcImportItem(
          machine: m,
          kind: PcImportKind.terminal,
          present: present(terminalServerId(m.id)),
        ),
      ],
  ];
}

/// Merges what the user [chosen] into [existing]:
/// - an opencode web UI becomes (or updates) an OpenCode server with its web
///   UI [passwords] (machine id → password);
/// - a DSH web UI becomes (or updates) a DSH server `<PC name> · DSH`
///   (DSH signs in by itself, nothing stored): at the PC's address, or at
///   its address through GoProxy ([dshUrls]) when it answers only on the PC
///   itself. [dshProblems] says why GoProxy could not open one;
/// - a terminal becomes one server per PC, at GoProxy's address [adminUrl].
///
/// A server is matched by its import id first, then ([_addedByHand]) by type
/// and address; a match keeps its name, zoom and other settings — only the address (and
/// the opencode password) are refreshed. Servers not chosen stay as they are.
PcImportPlan planPcImport({
  required List<Server> existing,
  required List<PcImportItem> chosen,
  required String adminUrl,
  Map<String, String> passwords = const {},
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
      index = servers.indexWhere((s) => _addedByHand(s, fresh.type, fresh.url));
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

  for (final item in chosen) {
    final m = item.machine;
    switch (item.kind) {
      case PcImportKind.opencode:
        final password = passwords[m.id];
        if (password == null || password.isEmpty) {
          skipped[m.name] = 'no web UI password set';
          continue;
        }
        merge(
          Server(
            id: item.serverId,
            name: m.name,
            url: m.webUiUrl,
            type: ServerType.opencode,
            password: password,
          ),
        );
      case PcImportKind.dsh:
        final url = m.dshOpenable ? m.dshUrl : dshUrls[m.id];
        if (url == null) {
          skipped['${m.name} DSH'] =
              dshProblems[m.id] ?? 'DSH web UI not running';
          continue;
        }
        merge(
          Server(
            id: item.serverId,
            name: '${m.name} · DSH',
            url: url,
            type: ServerType.dsh,
          ),
        );
      case PcImportKind.terminal:
        merge(
          terminalServer(machineId: m.id, pcName: m.name, adminUrl: adminUrl),
        );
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

/// Asks GoProxy for what the [chosen] ones need ([PcImportItem.needsWeb]: with
/// a WEB [session]), then plans the merge into [existing]: the list as it is
/// then, because asking the PCs takes seconds and the user may change it
/// meanwhile.
Future<PcImportPlan> importFromGoProxy({
  required GoProxyClient session,
  required List<PcImportItem> chosen,
  required List<Server> Function() existing,
  required String adminUrl,
  String? adminPassword,
}) async {
  final passwords = <String, String>{};
  final dshUrls = <String, String>{}, dshProblems = <String, String>{};
  for (final item in chosen.where((i) => i.needsWeb)) {
    final id = item.machine.id;
    if (item.kind == PcImportKind.opencode) {
      final password = await session.webUiPassword(
        id,
        adminPassword: adminPassword,
      );
      if (password != null) passwords[id] = password;
      continue;
    }
    if (!item.machine.dshRunning) continue;
    try {
      final link = await session.dshOpen(id, password: adminPassword);
      dshUrls[id] = dshServerBase(Uri.parse(link));
    } on GoProxyException catch (e) {
      if (e.status == 401) rethrow; // the caller asks for the password
      dshProblems[id] = e.status == 404
          ? 'DSH only on the PC itself; update GoProxy to open it here'
          : e.message;
    }
  }
  return planPcImport(
    existing: existing(),
    chosen: chosen,
    adminUrl: adminUrl,
    passwords: passwords,
    dshUrls: dshUrls,
    dshProblems: dshProblems,
  );
}
