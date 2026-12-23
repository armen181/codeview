import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:codeview/widgets/server_switch_controller.dart';

/// Draws a page switch: the next page slides in over the live one, which
/// darkens a little underneath, and at the end gives way to the real page.
///
/// Only this subtree changes while the finger moves, and the picture is
/// painted once (a [RepaintBoundary]) and then only moved. Touches pass
/// through to the pages below.
class ServerSwitchTransition extends StatelessWidget {
  const ServerSwitchTransition({
    super.key,
    required this.controller,
    required this.nameOf,
    required this.iconOf,
  });

  final ServerSwitchController controller;

  /// The page's name and symbol: shown while there is no picture of it.
  final String Function(String id) nameOf;
  final IconData Function(String id) iconOf;

  /// How dark the live page gets under the next one.
  static const double _shade = 0.35;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final id = controller.targetId;
          if (!controller.visible || id == null) return const SizedBox.shrink();
          final direction = controller.direction;
          return AnimatedBuilder(
            animation: controller.frames,
            child: RepaintBoundary(
              key: const Key('switch-page'),
              child: _NextPage(
                look: controller.look,
                name: nameOf(id),
                icon: iconOf(id),
              ),
            ),
            builder: (context, page) {
              final p = controller.progress.value;
              return Opacity(
                opacity: controller.opacity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      key: const Key('switch-shade'),
                      color: Colors.black.withValues(alpha: _shade * p),
                    ),
                    FractionalTranslation(
                      translation: Offset(direction * (1 - p), 0),
                      child: page,
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _NextPage extends StatelessWidget {
  const _NextPage({required this.look, required this.name, required this.icon});

  final Uint8List? look;
  final String name;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final look = this.look;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        boxShadow: const [
          // Lifts the page off the one below, on whichever side shows.
          BoxShadow(color: Color(0x59000000), blurRadius: 18),
        ],
      ),
      child: look != null
          ? Image.memory(
              look,
              key: const Key('switch-picture'),
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              gaplessPlayback: true,
              // A broken picture is no reason for an error on the screen.
              errorBuilder: (_, _, _) => const SizedBox.expand(),
            )
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 40, color: scheme.primary),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      name,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
