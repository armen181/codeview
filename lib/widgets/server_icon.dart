import 'package:flutter/material.dart';

import 'package:codeview/models/server.dart';

/// What a server is, by the logo of its web UI: opencode's frame, DeepSeek
/// Harness's whale; brackets for VS Code, a prompt for a terminal and a globe
/// for a web page.
class ServerIcon extends StatelessWidget {
  ServerIcon({super.key, required Server server, this.size = 40})
    : type = server.temporary ? ServerType.web : server.type;

  const ServerIcon.ofType(this.type, {super.key, this.size = 40});

  final ServerType type;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The logos keep their own colors in the light and the dark theme.
    final (label, color, mark) = switch (type) {
      ServerType.opencode => (
        'opencode',
        const Color(0xFF131010),
        const CustomPaint(painter: _OpencodeMark()),
      ),
      ServerType.dsh => (
        'DeepSeek Harness',
        Colors.white,
        const CustomPaint(painter: _WhaleMark()),
      ),
      ServerType.vscode => (
        'VS Code',
        const Color(0xFF0065A9),
        Icon(Icons.code_rounded, size: size * 0.65, color: Colors.white),
      ),
      ServerType.terminal => (
        'Terminal',
        const Color(0xFF0F172A),
        Icon(
          Icons.terminal_rounded,
          size: size * 0.65,
          color: const Color(0xFF4ADE80),
        ),
      ),
      ServerType.web => (
        'Web page',
        scheme.surfaceContainerHighest,
        Icon(Icons.public, size: size * 0.6, color: scheme.onSurfaceVariant),
      ),
    };
    final shape = BorderRadius.circular(size * 0.25);
    return Semantics(
      label: label,
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: color, borderRadius: shape),
        // Black on a dark menu and white on a light one keep an edge.
        foregroundDecoration: BoxDecoration(
          borderRadius: shape,
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: mark,
      ),
    );
  }
}

/// opencode's favicon (github.com/anomalyco/opencode, MIT), in its 512 grid.
class _OpencodeMark extends CustomPainter {
  const _OpencodeMark();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 512, size.height / 512);
    canvas.drawRect(
      const Rect.fromLTRB(192, 224, 320, 352),
      Paint()..color = const Color(0xFF5A5858),
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(const Rect.fromLTRB(128, 96, 384, 416))
        ..addRect(const Rect.fromLTRB(192, 160, 320, 352)),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_OpencodeMark oldDelegate) => false;
}

/// DeepSeek Harness's favicon (github.com/deepseek-ai/deepseek-harness,
/// MIT), in its 50 grid.
class _WhaleMark extends CustomPainter {
  const _WhaleMark();

  static final Path _whale = _pathOf(
    'M48.84 10.05C48.32 9.79 48.1 10.28 47.8 10.53C47.7 10.61 47.61 10.71 '
    '47.53 10.81C46.78 11.62 45.9 12.16 44.76 12.1C43.09 12 41.67 12.54 '
    '40.41 13.84C40.14 12.23 39.25 11.27 37.89 10.66C37.18 10.34 36.47 '
    '10.02 35.97 9.32C35.62 8.82 35.53 8.27 35.36 7.73C35.25 7.4 35.14 7.06 '
    '34.77 7.01C34.36 6.94 34.21 7.29 34.05 7.58C33.42 8.75 33.17 10.05 '
    '33.2 11.36C33.25 14.31 34.47 16.66 36.9 18.34C37.18 18.53 37.25 18.72 '
    '37.16 19C36.99 19.58 36.8 20.14 36.62 20.71C36.51 21.08 36.35 21.16 '
    '35.96 21C34.63 20.43 33.48 19.59 32.46 18.58C30.74 16.87 29.18 14.99 '
    '27.23 13.52C26.78 13.18 26.32 12.86 25.85 12.55C23.86 10.58 26.11 8.97 '
    '26.63 8.78C27.17 8.58 26.82 7.89 25.06 7.9C23.3 7.9 21.7 8.5 19.65 '
    '9.3C19.35 9.42 19.03 9.51 18.71 9.58C16.85 9.22 14.92 9.14 12.9 '
    '9.38C9.11 9.81 6.07 11.64 3.84 14.77C1.16 18.53 0.53 22.8 1.31 '
    '27.26C2.12 31.95 4.47 35.84 8.07 38.88C11.82 42.03 16.13 43.58 21.04 '
    '43.28C24.03 43.1 27.35 42.7 31.1 39.46C32.05 39.94 33.04 40.13 34.69 '
    '40.27C35.95 40.39 37.18 40.21 38.12 40.01C39.6 39.69 39.5 38.29 38.96 '
    '38.03C34.62 35.97 35.58 36.81 34.71 36.13C36.92 33.46 40.24 30.7 41.54 '
    '21.73C41.64 21.02 41.56 20.57 41.54 19.99C41.53 19.64 41.61 19.5 42 '
    '19.46C43.09 19.34 44.15 19.03 45.12 18.49C47.93 16.92 49.06 14.34 '
    '49.33 11.26C49.37 10.78 49.32 10.3 48.84 10.05ZM24.33 37.84C20.12 '
    '34.46 18.08 33.35 17.24 33.4C16.45 33.45 16.59 34.37 16.76 34.97C16.94 '
    '35.56 17.18 35.97 17.51 36.49C17.74 36.83 17.9 37.34 17.28 37.73C15.93 '
    '38.58 13.57 37.44 13.46 37.38C10.72 35.74 8.43 33.56 6.81 30.58C5.25 '
    '27.72 4.35 24.65 4.2 21.37C4.16 20.58 4.39 20.3 5.16 20.15C6.18 19.96 '
    '7.22 19.92 8.24 20.07C12.53 20.71 16.19 22.67 19.25 25.78C21 27.54 '
    '22.33 29.66 23.69 31.72C25.14 33.91 26.7 36 28.68 37.71C29.38 38.31 '
    '29.94 38.77 30.48 39.1C28.86 39.29 26.17 39.33 24.33 37.84ZM26.34 '
    '24.6C26.34 24.25 26.62 23.97 26.97 23.97C27.04 23.97 27.12 23.98 27.18 '
    '24.01C27.27 24.04 27.34 24.09 27.41 24.16C27.52 24.27 27.58 24.43 '
    '27.58 24.6C27.58 24.95 27.3 25.23 26.96 25.23C26.61 25.23 26.34 24.95 '
    '26.34 24.6ZM32.61 27.88C32.2 28.05 31.8 28.19 31.42 28.21C30.82 28.24 '
    '30.16 27.99 29.81 27.69C29.26 27.22 28.86 26.95 28.7 26.13C28.63 25.78 '
    '28.67 25.23 28.73 24.92C28.87 24.25 28.71 23.82 28.25 23.42C27.87 23.1 '
    '27.39 23.02 26.86 23.02C26.67 23.02 26.48 22.93 26.35 22.86C26.13 '
    '22.74 25.95 22.46 26.12 22.12C26.18 22.01 26.45 21.74 26.51 '
    '21.69C27.23 21.27 28.05 21.41 28.82 21.72C29.53 22.02 30.06 22.56 '
    '30.83 23.33C31.62 24.26 31.76 24.51 32.21 25.21C32.57 25.75 32.89 '
    '26.31 33.11 26.95C33.24 27.35 33.07 27.68 32.61 27.88Z',
  );

  /// An SVG path of absolute M, C and Z only.
  static Path _pathOf(String data) {
    final path = Path();
    for (final part in RegExp('([MCZ])([^MCZ]*)').allMatches(data)) {
      final n = [
        for (final v in part[2]!.trim().split(RegExp(r'\s+')))
          if (v.isNotEmpty) double.parse(v),
      ];
      switch (part[1]) {
        case 'M':
          path.moveTo(n[0], n[1]);
        case 'C':
          for (var i = 0; i < n.length; i += 6) {
            path.cubicTo(
              n[i],
              n[i + 1],
              n[i + 2],
              n[i + 3],
              n[i + 4],
              n[i + 5],
            );
          }
        case 'Z':
          path.close();
      }
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // A little air around it, as in its app icon.
    const scale = 0.78;
    canvas
      ..translate(size.width * (1 - scale) / 2, size.height * (1 - scale) / 2)
      ..scale(size.width * scale / 50, size.height * scale / 50)
      ..drawPath(_whale, Paint()..color = const Color(0xFF16181D));
  }

  @override
  bool shouldRepaint(_WhaleMark oldDelegate) => false;
}
