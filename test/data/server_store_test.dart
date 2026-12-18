import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/models/server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('load returns empty list when nothing saved', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await ServerStore().load(), isEmpty);
  });

  test('save then load round-trips the list', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final servers = [
      Server(id: '1', name: 'Kimi', url: 'http://a:1'),
      Server(id: '2', name: 'OpenCode', url: 'http://b:2'),
    ];
    await store.save(servers);
    expect(await store.load(), servers);
  });

  test('save then load preserves credentials', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final servers = [
      Server(
        id: '2',
        name: 'OpenCode',
        url: 'http://b:2',
        type: ServerType.opencode,
        password: 'Test-pass-12',
      ),
      Server(
        id: '3',
        name: 'Kimi',
        url: 'http://c:3',
        type: ServerType.kimi,
        token: 'tok-123',
      ),
    ];
    await store.save(servers);
    final loaded = await store.load();
    expect(loaded[0].type, ServerType.opencode);
    expect(loaded[0].password, 'Test-pass-12');
    expect(loaded[1].type, ServerType.kimi);
    expect(loaded[1].token, 'tok-123');
  });

  test('corrupt stored json falls back to empty list', () async {
    SharedPreferences.setMockInitialValues({'servers': 'not json{'});
    expect(await ServerStore().load(), isEmpty);
  });

  test('one corrupt record is skipped, the rest survive', () async {
    // A record missing the hard-cast 'id' field used to throw inside the
    // list comprehension and the blanket catch wiped the WHOLE list.
    const raw =
        '['
        '{"id":"ok","name":"Good","url":"http://a:1"},'
        '{"name":"no-id","url":"http://bad:1"},'
        '{"id":"ok2","name":"Good2","url":"http://b:2"}'
        ']';
    SharedPreferences.setMockInitialValues({'servers': raw});
    final loaded = await ServerStore().load();
    expect(loaded.map((s) => s.id).toList(), ['ok', 'ok2']);
  });

  test('non-map entries are skipped without dropping the list', () async {
    const raw = '[{"id":"ok","name":"Good","url":"http://a:1"}, 42, null]';
    SharedPreferences.setMockInitialValues({'servers': raw});
    final loaded = await ServerStore().load();
    expect(loaded.map((s) => s.id).toList(), ['ok']);
  });
}
