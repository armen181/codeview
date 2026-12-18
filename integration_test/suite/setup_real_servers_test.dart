import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/models/server.dart';

/// Writes the real kimi/opencode servers into the device prefs WITHOUT
/// pumping the app — pumping starts live webviews that outlive the test
/// and corrupt the run. Upserts by name: existing servers with the same
/// name are replaced (URL + credentials refreshed), others are kept, and
/// missing ones are added. Re-runs are safe.
///
/// OpenCode Real points at this PC's LAN address (192.168.5.138:4096 —
/// `opencode web`) and carries the credentials for automatic Basic auth.
/// Kimi Real keeps the LAN address used by the codesync setup
/// (192.168.5.137) — note the kimi-code server on this PC currently binds
/// 127.0.0.1, so reaching it from the phone requires a LAN bind.
///
/// Run standalone: tool/setup_device.sh (or flutter test ... -d `<id>`).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('setup real servers on device', () async {
    // The real servers' password is never in the repo: pass it with
    // --dart-define=REAL_SERVER_PASSWORD=… (tool/setup_device.sh reads it
    // from the environment).
    const password = String.fromEnvironment('REAL_SERVER_PASSWORD');
    if (password.isEmpty) {
      fail('Set REAL_SERVER_PASSWORD (see tool/setup_device.sh).');
    }
    final store = ServerStore();
    final existing = await store.load();
    final names = {for (final s in existing) s.name};

    final kimi = Server.create(
      name: 'Kimi Real',
      url: 'http://192.168.5.137:58627',
      type: ServerType.kimi,
      token: password,
    );
    final opencode = Server.create(
      name: 'OpenCode Real',
      url: 'http://192.168.5.138:4096',
      type: ServerType.opencode,
      password: password,
    );

    final servers = [
      // Upsert by name: refresh URL/credentials of same-name servers,
      // keep the server's own text size.
      for (final s in existing)
        if (s.name == kimi.name)
          Server(
            id: s.id,
            name: kimi.name,
            url: kimi.url,
            type: kimi.type,
            token: kimi.token,
            password: kimi.password,
            zoomPortrait: s.zoomPortrait,
            zoomLandscape: s.zoomLandscape,
          )
        else if (s.name == opencode.name)
          Server(
            id: s.id,
            name: opencode.name,
            url: opencode.url,
            type: opencode.type,
            token: opencode.token,
            password: opencode.password,
            zoomPortrait: s.zoomPortrait,
            zoomLandscape: s.zoomLandscape,
          )
        else
          s,
      if (!names.contains(kimi.name)) kimi,
      if (!names.contains(opencode.name)) opencode,
    ];
    await store.save(servers);

    final after = await store.load();
    debugPrint(
      'Servers on device: '
      '${after.map((s) => '${s.name} -> ${s.url}').toList()}',
    );
    expect(
      after.map((s) => s.name),
      containsAll(['Kimi Real', 'OpenCode Real']),
    );
  });
}
