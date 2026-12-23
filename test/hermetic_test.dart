import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/stuck_pages.dart';

void main() {
  test('tests reach this computer only (flutter_test_config.dart)', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    expect(
      await probeServer(Uri.parse('http://127.0.0.1:${server.port}')),
      isTrue,
    );
    await expectLater(
      Socket.connect('192.0.2.1', 80, timeout: const Duration(seconds: 1)),
      throwsA(
        isA<SocketException>().having(
          (e) => e.message,
          'message',
          contains('only reach this computer'),
        ),
      ),
    );
  });
}
