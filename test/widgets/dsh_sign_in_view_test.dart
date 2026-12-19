import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/dsh_sign_in_view.dart';

const _server = Server(
  id: 'goproxy-dsh-pc1',
  name: 'PC1 · DSH',
  url: 'http://192.0.2.5:3080/',
  type: ServerType.dsh,
);

Future<void> _pump(
  WidgetTester tester, {
  required DshNotice notice,
  ValueChanged<Uri>? onLink,
  VoidCallback? onRetry,
  VoidCallback? onOpenGoProxy,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: DshSignInView(
        notice: notice,
        server: _server,
        onLink: onLink ?? (_) {},
        onRetry: onRetry ?? () {},
        onOpenGoProxy: onOpenGoProxy,
      ),
    ),
  ),
);

void main() {
  testWidgets('shows the message', (tester) async {
    await _pump(tester, notice: const DshNotice('Sign-in cancelled.'));
    expect(find.text('Sign-in cancelled.'), findsOneWidget);
  });

  testWidgets('a pasted link for this server signs in', (tester) async {
    Uri? got;
    await _pump(tester, notice: const DshNotice('x'), onLink: (l) => got = l);
    await tester.enterText(
      find.byKey(const Key('dsh-sign-in-link')),
      'http://192.0.2.5:3080/?token=t',
    );
    await tester.tap(find.byKey(const Key('dsh-sign-in-submit')));
    await tester.pump();
    expect(got?.queryParameters['token'], 't');
  });

  testWidgets('a link for another address is refused', (tester) async {
    Uri? got;
    await _pump(tester, notice: const DshNotice('x'), onLink: (l) => got = l);
    await tester.enterText(
      find.byKey(const Key('dsh-sign-in-link')),
      'http://192.0.2.9:3080/?token=t',
    );
    await tester.tap(find.byKey(const Key('dsh-sign-in-submit')));
    await tester.pump();
    expect(got, isNull);
    expect(find.text('That link is for another address.'), findsOneWidget);
  });

  testWidgets('text that is not a login link is refused', (tester) async {
    Uri? got;
    await _pump(tester, notice: const DshNotice('x'), onLink: (l) => got = l);
    await tester.enterText(
      find.byKey(const Key('dsh-sign-in-link')),
      'http://192.0.2.5:3080/',
    );
    await tester.tap(find.byKey(const Key('dsh-sign-in-submit')));
    await tester.pump();
    expect(got, isNull);
    expect(find.textContaining('not a DSH login link'), findsOneWidget);
  });

  testWidgets('Try again calls onRetry', (tester) async {
    var retried = 0;
    await _pump(tester, notice: const DshNotice('x'), onRetry: () => retried++);
    await tester.tap(find.byKey(const Key('dsh-sign-in-retry')));
    expect(retried, 1);
  });

  testWidgets('Open GoProxy only when offered', (tester) async {
    var opened = 0;
    await _pump(
      tester,
      notice: const DshNotice('x'),
      onOpenGoProxy: () => opened++,
    );
    expect(find.byKey(const Key('dsh-sign-in-goproxy')), findsNothing);
    await _pump(
      tester,
      notice: const DshNotice('x', offerGoProxy: true),
      onOpenGoProxy: () => opened++,
    );
    await tester.tap(find.byKey(const Key('dsh-sign-in-goproxy')));
    expect(opened, 1);
  });
}
