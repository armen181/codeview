import 'dart:typed_data';

import 'package:flutter/material.dart';

/// The finger-following slide transition shown while the user drags in the
/// bottom gesture zone to switch servers.
///
/// The current screen slides OUT to one side while the next screen slides
/// IN from the opposite side — [progress] is 0 (current fully visible) to
/// 1 (target fully visible) and follows the finger 1:1, so dragging back
/// reverses it. Each face carries the blue edge border once it has
/// content.
///
/// The REAL webviews cannot be moved outside their slots cheaply during a
/// drag (platform views), so the faces are page snapshots. Captures are
/// asynchronous; until one lands the corresponding face is TRANSPARENT
/// (the live webviews show through underneath), so the transition never
/// flashes a blank surface at drag start. The current face anchors its
/// slide at [currentSlideBase] — the progress where its capture landed —
/// so it never jumps from the static live position. On commit the live
/// webviews swap underneath behind the fully-covering target face, which
/// is invisible because both are already loaded.
class ServerSwitchTransition extends StatelessWidget {
  const ServerSwitchTransition({
    super.key,
    required this.currentSnapshot,
    required this.targetSnapshot,
    required this.progress,
    this.currentFailed = false,
    this.targetFailed = false,
    this.direction = 1,
    this.currentSlideBase = 0,
  });

  /// Snapshot of the currently visible server's page; null until the
  /// capture lands — the face is transparent until then (live page shows
  /// through).
  final Uint8List? currentSnapshot;

  /// Snapshot of the server being switched to; null until captured.
  final Uint8List? targetSnapshot;

  /// True when the respective server is in the failed state — its face
  /// shows the static error page instead of a snapshot.
  final bool currentFailed;
  final bool targetFailed;

  /// 0..1 — how far the switch has progressed (finger-following).
  final double progress;

  /// +1 = next server (target arrives from the right), -1 = previous
  /// (target arrives from the left).
  final int direction;

  /// The progress value at which [currentSnapshot] arrived. The current
  /// face is static (transparent → live page) up to this point, then maps
  /// progress base..1 onto its full slide-out, so the captured image
  /// continues exactly where the live page stood.
  final double currentSlideBase;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    final base = currentSlideBase.clamp(0.0, 1.0);
    // Slide amount for the current face, anchored at the capture moment.
    final slide = base >= 1.0 ? p : ((p - base) / (1.0 - base)).clamp(0.0, 1.0);
    final width = MediaQuery.sizeOf(context).width;
    // Current screen slides out toward -direction; the target starts at
    // +direction and slides in.
    final currentOffset = Offset(-direction * slide * width, 0);
    final targetOffset = Offset(direction * (1 - p) * width, 0);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Transform.translate(
            offset: currentOffset,
            child: _face(
              context,
              currentSnapshot,
              currentFailed,
              transparentWhilePending: true,
            ),
          ),
          Transform.translate(
            offset: targetOffset,
            child: _face(context, targetSnapshot, targetFailed),
          ),
        ],
      ),
    );
  }

  Widget _face(
    BuildContext context,
    Uint8List? snapshot,
    bool failed, {
    bool transparentWhilePending = false,
  }) {
    final Widget child;
    if (failed) {
      child = const _FailedFace();
    } else if (snapshot == null) {
      child = transparentWhilePending
          ? const SizedBox.expand(key: ValueKey('live'))
          : ColoredBox(
              key: const ValueKey('waiting'),
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            );
    } else {
      // Fade the snapshot in when it arrives so it never pops in mid-drag.
      child = Image.memory(
        snapshot,
        key: ValueKey(snapshot),
        fit: BoxFit.cover,
        gaplessPlayback: true,
      );
    }
    final hasContent = failed || snapshot != null;
    // Keep one stable wrapper so the AnimatedSwitcher state survives the
    // snapshot arriving; the border paints in with the content.
    return Container(
      decoration: BoxDecoration(
        border: Border.fromBorderSide(
          BorderSide(
            color: hasContent ? const Color(0xFF2196F3) : Colors.transparent,
            width: 1.5,
          ),
        ),
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: child,
      ),
    );
  }
}

/// Static "Failed to load page" face — shown instead of a screenshot when
/// the server's webview is in the failed state (a raw capture of a failed
/// webview is a blank white surface).
class _FailedFace extends StatelessWidget {
  const _FailedFace();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text('Failed to load page', style: theme.textTheme.titleMedium),
          ],
        ),
      ),
    );
  }
}
