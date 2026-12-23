import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Reads and writes a list of JSON objects under one key of
/// SharedPreferences (the servers, the bookmarks).
///
/// What cannot be read is never lost silently: before the shortened list
/// can be saved over it, the stored text is copied to `<key>.backup`.
class JsonListStore<T> {
  const JsonListStore({
    required this.key,
    required this.decode,
    required this.encode,
  });

  final String key;
  final T Function(Map<String, dynamic> json) decode;
  final Map<String, dynamic> Function(T item) encode;

  String get backupKey => '$key.backup';

  /// The readable entries: ONE corrupt or legacy record must not wipe the
  /// whole list. [onUnreadable] gets how many were not (1 when the text as
  /// a whole is broken).
  Future<List<T>> load({void Function(int count)? onUnreadable}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return const [];
      final items = <T>[];
      var unreadable = 0;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) throw const FormatException('not a list');
        for (final item in decoded) {
          try {
            items.add(decode(item as Map<String, dynamic>));
          } catch (_) {
            unreadable++;
          }
        }
      } on FormatException {
        unreadable = 1;
      }
      if (unreadable > 0 && prefs.getString(backupKey) != raw) {
        await prefs.setString(backupKey, raw);
        onUnreadable?.call(unreadable);
      }
      return items;
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<T> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode([for (final item in items) encode(item)]),
      );
    } catch (_) {
      // A failing store must not crash the UI.
    }
  }
}
