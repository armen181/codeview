import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/server_webview.dart';

void main() {
  test('a page that does not answer counts as no answer', () async {
    final never = Completer<Object?>();
    expect(
      await askPage(() => never.future, limit: const Duration(milliseconds: 5)),
      isNull,
    );
  });

  test('neither does one that fails; an answer is passed on', () async {
    expect(await askPage(() async => throw StateError('gone')), isNull);
    expect(await askPage(() async => 'text'), 'text');
  });
}
