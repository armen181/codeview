import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/dsh/dsh_page_sign_in.dart';
import 'package:codeview/dsh/dsh_sign_in.dart';

class _Page {
  _Page({bool active = true}) {
    signIn = DshPageSignIn(
      ask: ({required bool force}) {
        asks.add(force);
        return reply();
      },
      onChanged: () => changes++,
      active: active,
    );
  }

  late final DshPageSignIn signIn;
  final asks = <bool>[];
  int changes = 0;

  /// What the owner answers: null = a link is on its way.
  Future<DshNotice?> Function() reply = () async => null;
}

void main() {
  const page = 'http://192.0.2.5:3080/';
  const link = 'http://192.0.2.5:3080/?token=t';

  test('a 401 asks for a link and shows the spinner', () async {
    final p = _Page();
    p.signIn.unauthorized(page);
    expect(p.signIn.phase, DshPagePhase.signingIn);
    await pumpEventQueue();
    expect(p.asks, [false]);
    // The link loads and the page renders: done.
    p.signIn.linkLoading();
    p.signIn.loadStopped(page);
    expect(p.signIn.phase, DshPagePhase.none);
  });

  test("the 401 page's own load stop keeps the spinner", () async {
    final p = _Page();
    p.signIn.unauthorized(page);
    p.signIn.loadStopped(page);
    expect(p.signIn.phase, DshPagePhase.signingIn);
  });

  test(
    'a refused login link becomes a notice, never an endless spinner',
    () async {
      final p = _Page();
      p.signIn.linkLoading();
      expect(p.signIn.phase, DshPagePhase.signingIn);
      p.signIn.unauthorized(link);
      expect(p.signIn.phase, DshPagePhase.notice);
      expect(
        p.signIn.notice!.message,
        contains('did not accept that login link'),
      );
      // No second automatic request for the refused link.
      await pumpEventQueue();
      expect(p.asks, isEmpty);
    },
  );

  test('a notice from the owner is shown', () async {
    final p = _Page()
      ..reply = () async => const DshNotice('Sign-in cancelled.');
    p.signIn.unauthorized(page);
    await pumpEventQueue();
    expect(p.signIn.phase, DshPagePhase.notice);
    expect(p.signIn.notice!.message, 'Sign-in cancelled.');
  });

  test('an unexpected error becomes a notice', () async {
    final p = _Page()..reply = () async => throw StateError('vault');
    p.signIn.unauthorized(page);
    await pumpEventQueue();
    expect(p.signIn.phase, DshPagePhase.notice);
    expect(p.signIn.notice!.message, contains('Could not sign in to DSH'));
  });

  test('Try again asks with force', () async {
    final p = _Page()..reply = () async => const DshNotice('x');
    p.signIn.unauthorized(page);
    await pumpEventQueue();
    p.reply = () async => null;
    p.signIn.retry();
    expect(p.signIn.phase, DshPagePhase.signingIn);
    await pumpEventQueue();
    expect(p.asks, [false, true]);
  });

  test('one request at a time per page', () async {
    final pending = Completer<DshNotice?>();
    final p = _Page()..reply = () => pending.future;
    p.signIn.unauthorized(page);
    p.signIn.unauthorized(page);
    await pumpEventQueue();
    expect(p.asks, hasLength(1));
    pending.complete(null);
  });

  test('a page that is not visible signs in once it becomes visible', () async {
    final p = _Page(active: false);
    p.signIn.unauthorized(page);
    await pumpEventQueue();
    expect(p.asks, isEmpty);
    expect(p.signIn.phase, DshPagePhase.none);
    p.signIn.setActive(true);
    await pumpEventQueue();
    expect(p.asks, [false]);
    // Becoming visible again later does not ask again.
    p.signIn.setActive(false);
    p.signIn.setActive(true);
    await pumpEventQueue();
    expect(p.asks, [false]);
  });

  test(
    'renderer death resets; the rebuilt page asks again on its 401',
    () async {
      final p = _Page();
      p.signIn.linkLoading();
      p.signIn.rendererGone();
      expect(p.signIn.phase, DshPagePhase.none);
      p.signIn.unauthorized(page);
      await pumpEventQueue();
      expect(p.asks, [false]);
    },
  );

  test(
    'DshLink hand-overs compare by identity (the same link twice loads twice)',
    () {
      final uri = Uri.parse(link);
      expect(DshLink(uri) == DshLink(uri), isFalse);
    },
  );
}
