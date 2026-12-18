import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/models/bookmark.dart';

/// Persists the user's bookmarks (name + URL) in SharedPreferences.
class BookmarksStore {
  const BookmarksStore();

  static const String _key = 'bookmarks';

  Future<List<Bookmark>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      // Per-item isolation: ONE corrupt record must not wipe the whole
      // list — bad entries are skipped, the rest survive.
      final bookmarks = <Bookmark>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          try {
            bookmarks.add(Bookmark.fromJson(item));
          } catch (_) {}
        }
      }
      return bookmarks;
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<Bookmark> bookmarks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final b in bookmarks) b.toJson()]),
      );
    } catch (_) {
      // A failing store must not crash the UI.
    }
  }
}
