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

/// Merges [machines] into [existing]: each PC whose opencode web UI can be
/// opened becomes (or updates) an OpenCode server with its web UI
/// [passwords] (machine id → password). A server is matched by its import
/// id first, then by address; a match keeps its name, zoom and other
/// settings — only the address and password are refreshed.
PcImportPlan planPcImport({
  required List<Server> existing,
  required List<GpMachine> machines,
  required Map<String, String> passwords,
}) {
  final servers = [...existing];
  final added = <String>[], updated = <String>[], unchanged = <String>[];
  final skipped = <String, String>{};
  for (final m in machines) {
    if (!m.webUiOpenable) {
      skipped[m.name] = _whySkipped(m);
      continue;
    }
    final password = passwords[m.id];
    if (password == null || password.isEmpty) {
      skipped[m.name] = 'no web UI password set';
      continue;
    }
    final url = m.webUiUrl;
    var index = servers.indexWhere((s) => s.id == importedServerId(m.id));
    if (index < 0) {
      index = servers.indexWhere(
        (s) => s.type == ServerType.opencode && _norm(s.url) == _norm(url),
      );
    }
    if (index < 0) {
      servers.add(
        Server(
          id: importedServerId(m.id),
          name: m.name,
          url: url,
          type: ServerType.opencode,
          password: password,
        ),
      );
      added.add(m.name);
      continue;
    }
    final current = servers[index];
    if (_norm(current.url) == _norm(url) && current.password == password) {
      unchanged.add(current.name);
      continue;
    }
    servers[index] = current.copyWith(url: url, password: password);
    updated.add(current.name);
  }
  return PcImportPlan(
    servers: servers,
    added: added,
    updated: updated,
    unchanged: unchanged,
    skipped: skipped,
  );
}

/// Fetches the Remote PCs and the web UI password of every openable one
/// (needs a WEB session: [session] from the connect login, or a fresh
/// login), then plans the merge into [existing].
Future<PcImportPlan> importGoProxyPcs({
  required GoProxyClient session,
  required List<Server> existing,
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
  return planPcImport(
    existing: existing,
    machines: machines,
    passwords: passwords,
  );
}
