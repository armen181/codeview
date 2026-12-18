import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/bookmarks_store.dart';
import 'package:codeview/models/bookmark.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('load returns empty when nothing saved', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await BookmarksStore().load(), isEmpty);
  });

  test('save then load round-trips the bookmarks', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarksStore();
    final bookmarks = [
      const Bookmark(name: 'My site', url: 'http://192.168.5.138:8080'),
      const Bookmark(name: 'GitHub', url: 'https://github.com'),
    ];
    await store.save(bookmarks);
    expect(await store.load(), bookmarks);
  });

  test('corrupt data falls back to empty', () async {
    SharedPreferences.setMockInitialValues({'bookmarks': 'not json'});
    expect(await BookmarksStore().load(), isEmpty);
  });

  test('one corrupt record is skipped, the rest survive', () async {
    const raw =
        '['
        '{"name":"Good","url":"http://a:1"},'
        '{"name":"no-url"},'
        '{"name":"Good2","url":"http://b:2"}'
        ']';
    SharedPreferences.setMockInitialValues({'bookmarks': raw});
    final loaded = await BookmarksStore().load();
    expect(loaded.map((b) => b.url).toList(), ['http://a:1', 'http://b:2']);
  });
}
