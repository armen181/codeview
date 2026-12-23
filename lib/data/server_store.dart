import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/json_list_store.dart';
import 'package:codeview/models/server.dart';

/// Persists the server list as JSON in SharedPreferences, and which one was
/// shown last.
class ServerStore {
  const ServerStore();

  static const String _activeKey = 'activeServer';

  static final JsonListStore<Server> _list = JsonListStore(
    key: 'servers',
    decode: Server.fromJson,
    encode: (s) => s.toJson(),
  );

  Future<List<Server>> load({void Function(int count)? onUnreadable}) =>
      _list.load(onUnreadable: onUnreadable);

  Future<void> save(List<Server> servers) => _list.save(servers);

  /// The id of the server shown last; null: none yet.
  Future<String?> loadActiveId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_activeKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveActiveId(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeKey, id);
    } catch (_) {}
  }
}
