import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/platform/other_apps.dart';

void main() {
  test('asks with the address, also when it is written wrongly', () {
    String? ask(String link) => otherAppQuestion(Uri.parse(link));
    expect(ask('mailto:a%2Bb@example.test'), 'Write to a+b@example.test?');
    expect(ask('sms:100'), 'Send a message to 100?');
    expect(ask('tel:%FF'), 'Call %FF?');
    expect(ask('mailto:?subject=Hi'), 'Write an e-mail?');
    expect(ask('intent://x#Intent;end'), isNull);
    expect(ask('https://example.test'), isNull);
  });
}
