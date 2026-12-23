import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/server_icon.dart';

Server _server(ServerType type, {bool temporary = false}) => Server(
  id: 's',
  name: 'PC',
  url: 'http://pc.test:1',
  type: type,
  temporary: temporary,
);

void main() {
  /// The brightness (0 black … 255 white) of the drawn icon at places given
  /// in the 50 x 50 grid of the official drawings.
  Future<List<int>> look(
    WidgetTester tester,
    Server server,
    List<Offset> places,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: const Key('shot'),
            child: ServerIcon(server: server, size: 500),
          ),
        ),
      ),
    );
    final box = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('shot')),
    );
    expect(box.size, const Size.square(500));
    final bytes = (await tester.runAsync(() async {
      final image = await box.toImage();
      return image.toByteData(format: ui.ImageByteFormat.rawRgba);
    }))!;
    return [
      for (final p in places)
        bytes.getUint8(((p.dy * 10).round() * 500 + (p.dx * 10).round()) * 4),
    ];
  }

  testWidgets('opencode has its logo: a white frame, half filled, on black', (
    tester,
  ) async {
    final [corner, frame, hole, fill] = await look(
      tester,
      _server(ServerType.opencode),
      // Its favicon has a 512 grid: 64,256 / 160,256 / 256,190 / 256,288.
      const [Offset(6, 25), Offset(15.6, 25), Offset(25, 18.5), Offset(25, 28)],
    );
    expect(corner, lessThan(40));
    expect(frame, greaterThan(230));
    expect(hole, lessThan(40));
    expect(fill, inInclusiveRange(60, 120));
    expect(find.bySemanticsLabel('opencode'), findsOneWidget);
  });

  testWidgets('DSH has its logo: the black whale on white', (tester) async {
    final [corner, back, belly, tail, curve] = await look(
      tester,
      _server(ServerType.dsh),
      // The whale's own grid is drawn at 78 %, in the middle.
      [
        const Offset(6, 6),
        for (final p in const [
          Offset(22, 15),
          Offset(12, 28),
          Offset(42, 14),
          Offset(39.7, 30),
        ])
          p * 0.78 + const Offset(5.5, 5.5),
      ],
    );
    expect(corner, greaterThan(230));
    expect(back, lessThan(60));
    expect(belly, greaterThan(230));
    expect(tail, lessThan(60));
    expect(curve, greaterThan(230), reason: 'just outside its back');
    expect(find.bySemanticsLabel('DeepSeek Harness'), findsOneWidget);
  });

  testWidgets('VS Code has its brackets, a terminal its prompt, a browser page '
      'the globe', (tester) async {
    await look(tester, _server(ServerType.vscode), const []);
    expect(find.byIcon(Icons.code_rounded), findsOneWidget);
    expect(find.bySemanticsLabel('VS Code'), findsOneWidget);
    await look(tester, _server(ServerType.terminal), const []);
    expect(find.byIcon(Icons.terminal_rounded), findsOneWidget);
    expect(find.bySemanticsLabel('Terminal'), findsOneWidget);
    await look(tester, _server(ServerType.web, temporary: true), const []);
    expect(find.byIcon(Icons.public), findsOneWidget);
  });
}
