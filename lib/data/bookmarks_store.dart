import 'package:codeview/data/json_list_store.dart';
import 'package:codeview/models/bookmark.dart';

/// Persists the user's bookmarks (name + URL) in SharedPreferences.
class BookmarksStore {
  const BookmarksStore();

  static final JsonListStore<Bookmark> _list = JsonListStore(
    key: 'bookmarks',
    decode: Bookmark.fromJson,
    encode: (b) => b.toJson(),
  );

  Future<List<Bookmark>> load({void Function(int count)? onUnreadable}) =>
      _list.load(onUnreadable: onUnreadable);

  Future<void> save(List<Bookmark> bookmarks) => _list.save(bookmarks);
}
