import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/widgets/motion.dart';
import 'package:codeview/widgets/voice_input_button.dart';

/// The push-to-talk dock on the right edge of OpenCode pages: one rounded
/// panel (dark, translucent, opencode-like) stacking
///
/// 1. the AI-edit mic (only when [showAi]),
/// 2. the mic — the largest segment.
///
/// opencode's touch bar has no button here: it shows by itself while the
/// composer holds text (opencode/composer_script.dart).
///
/// Recording state is drawn by the mic segments themselves (they follow
/// [controller]).
class PttDock extends StatefulWidget {
  const PttDock({
    super.key,
    required this.controller,
    required this.showAi,
    required this.onMicStart,
    required this.onAiStart,
    required this.onPressEnd,
    required this.onPressCancel,
    this.onPressInterrupted,
    this.aiThinking = false,
  });

  final SpeechController controller;

  /// The AI is working: the AI segment animates its sparkles; without an
  /// AI segment the mic morphs into them.
  final bool aiThinking;

  /// Show the AI-edit mic segment.
  final bool showAi;

  /// Starts dictation from the mic segment.
  final VoidCallback onMicStart;

  /// Starts an AI-edit dictation from the AI segment.
  final VoidCallback onAiStart;
  final VoidCallback onPressEnd;
  final VoidCallback onPressCancel;

  /// See [VoiceInputButton.onPressInterrupted].
  final VoidCallback? onPressInterrupted;

  @override
  State<PttDock> createState() => _PttDockState();
}

class _PttDockState extends State<PttDock> with WidgetsBindingObserver {
  /// One finger drives the dock at a time (across all segments).
  final _lock = PttPointerLock();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// No recording out of sight: a hands-free dictation ends when the dock
  /// hides ([DockAutoHide]), another page covers it, or it goes away.
  void _endHandsFree() {
    if (!widget.controller.handsFree) return;
    // After this frame: the listeners cannot rebuild during a build.
    scheduleMicrotask(widget.onPressInterrupted ?? widget.controller.interrupt);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _endHandsFree();
  }

  @override
  void dispose() {
    _endHandsFree();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// No recording in the background (the screen went off, another app).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      (widget.onPressInterrupted ?? widget.controller.interrupt)();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final w = widget;
    return Container(
      key: const Key('ptt-dock'),
      width: 60,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (w.showAi) ...[
            VoiceInputButton(
              ai: true,
              height: 56,
              thinking: w.aiThinking,
              pointerLock: _lock,
              controller: w.controller,
              onPressStart: w.onAiStart,
              onPressEnd: w.onPressEnd,
              onPressCancel: w.onPressCancel,
              onPressInterrupted: w.onPressInterrupted,
            ),
            const _DockDivider(),
          ],
          VoiceInputButton(
            pointerLock: _lock,
            thinking: w.aiThinking && !w.showAi,
            controller: w.controller,
            onPressStart: w.onMicStart,
            onPressEnd: w.onPressEnd,
            onPressCancel: w.onPressCancel,
            onPressInterrupted: w.onPressInterrupted,
          ),
        ],
      ),
    );
  }
}

class _DockDivider extends StatelessWidget {
  const _DockDivider();

  @override
  Widget build(BuildContext context) => Container(
    height: 1,
    margin: const EdgeInsets.symmetric(horizontal: 12),
    color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
  );
}

/// Slides the PTT dock (and what belongs to it) off to the right and fades
/// it out while [hidden] — e.g. an opencode bottom sheet is open — and
/// brings it back after. While it is hidden, touches pass through and the
/// animations inside stand still (they would cost battery for nothing).
class DockAutoHide extends StatelessWidget {
  const DockAutoHide({super.key, required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: hidden,
    child: AnimatedSlide(
      offset: hidden ? const Offset(1.3, 0) : Offset.zero,
      duration: motion(context, const Duration(milliseconds: 240)),
      curve: hidden ? Curves.easeInCubic : Curves.easeOutBack,
      child: AnimatedOpacity(
        opacity: hidden ? 0 : 1,
        duration: motion(context, const Duration(milliseconds: 200)),
        child: TickerMode(enabled: !hidden, child: child),
      ),
    ),
  );
}
