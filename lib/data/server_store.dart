import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/models/server.dart';

/// Persists the server list as JSON in SharedPreferences.
class ServerStore {
  const ServerStore();

  static const String _key = 'servers';

  Future<List<Server>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      // Per-item isolation: ONE corrupt or legacy record must not wipe
      // the whole list — bad entries are skipped, the rest survive.
      final servers = <Server>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          try {
            servers.add(Server.fromJson(item));
          } catch (_) {}
        }
      }
      return servers;
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<Server> servers) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final s in servers) s.toJson()]),
      );
    } catch (_) {
      // A failing store must not crash the UI; HomeScreen tolerates it.
    }
  }
}
