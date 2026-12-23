import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/widgets/ai_sparkles.dart';

/// A press released sooner than this is a mis-tap: the PTT session is
/// cancelled silently instead of ending (no "No speech detected").
const Duration kPttQuickTapGuard = Duration(milliseconds: 300);

/// One finger at a time across the whole PTT dock: the first segment
/// touched owns the gesture, and touches on OTHER segments are ignored
/// until it is released (a second finger must never cancel, end or toggle
/// a dictation in progress).
class PttPointerLock {
  int? _owner;

  /// True when [pointer] may drive a segment (no other finger owns it).
  bool claim(int pointer) {
    if (_owner != null && _owner != pointer) return false;
    _owner = pointer;
    return true;
  }

  void release(int pointer) {
    if (_owner == pointer) _owner = null;
  }
}

/// Push-to-talk microphone segment of the PTT dock.
///
/// Press-and-hold to dictate: [onPressStart] fires on touch-down,
/// [onPressEnd] on release, [onPressCancel] when the press was a mis-tap
/// shorter than [kPttQuickTapGuard], so a stray touch never ends in "No
/// speech detected". When the SYSTEM takes a longer hold away (e.g. another
/// window steals the touch) it is [onPressInterrupted]: what was said is
/// kept, not thrown away. The hold is tracked by pointer id — finger
/// drift or a slow slide never aborts it (a tap recognizer would cancel
/// once the pointer moves past touch slop).
///
/// Drawn as a dock segment (no circle): transparent at rest so the dock's
/// panel shows through; while listening a rounded pad fills with the
/// accent colour and a soft glow pulses around it. Visual state follows
/// the [controller]:
///
/// - idle: neutral mic icon
/// - listening: accent pad + pulsing glow
/// - processing: spinner
/// - error: accent pad (a SnackBar with the reason comes from the
///   controller)
///
/// With [ai] set, the segment is the AI-edit variant: a sparkles icon in
/// the tertiary colour (dictation there is routed to the AI editing flow).
class VoiceInputButton extends StatefulWidget {
  const VoiceInputButton({
    super.key,
    required this.controller,
    required this.onPressStart,
    required this.onPressEnd,
    required this.onPressCancel,
    this.onPressInterrupted,
    this.ai = false,
    this.height = 64,
    this.pointerLock,
    this.thinking = false,
  });

  final SpeechController controller;
  final VoidCallback onPressStart;
  final VoidCallback onPressEnd;
  final VoidCallback onPressCancel;

  /// [SpeechController.interrupt] when not given.
  final VoidCallback? onPressInterrupted;

  /// Renders the AI-edit variant (sparkles icon, tertiary accent).
  final bool ai;

  /// Segment height inside the dock (width is fixed at 60).
  final double height;

  /// Shared with the other dock segments (one finger at a time).
  final PttPointerLock? pointerLock;

  /// The AI is working on this segment's dictation: the glyph becomes the
  /// animated sparkles (the plain mic morphs into them).
  final bool thinking;

  @override
  State<VoiceInputButton> createState() => _VoiceInputButtonState();
}

class _VoiceInputButtonState extends State<VoiceInputButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// The pointer currently holding the button. Press-and-hold must
  /// tolerate finger drift (a TapGestureRecognizer aborts the hold once
  /// the pointer moves past touch slop — the button would silently release
  /// mid-dictation), so the gesture is tracked by pointer id like the
  /// drawer/switch detectors, not by tap callbacks.
  int? _pointer;

  /// Fires once the press outlasts [kPttQuickTapGuard]; a release before
  /// that is a mis-tap and cancels instead of ending.
  Timer? _guard;
  bool _pastGuard = false;

  @override
  void didUpdateWidget(covariant VoiceInputButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncPulse);
      widget.controller.addListener(_syncPulse);
    }
    _syncPulse();
  }

  @override
  void initState() {
    super.initState();
    // The pulse must follow the controller's state transitions itself —
    // the parent does not rebuild this widget on every state change, so
    // listening here is what actually starts/stops the glow animation.
    widget.controller.addListener(_syncPulse);
    _syncPulse();
  }

  void _syncPulse() {
    if (widget.controller.state == VoiceInputState.listening) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_pointer != null) return; // ignore extra fingers
    if (!(widget.pointerLock?.claim(event.pointer) ?? true)) return;
    _pointer = event.pointer;
    _pastGuard = false;
    _guard?.cancel();
    _guard = Timer(kPttQuickTapGuard, () => _pastGuard = true);
    widget.onPressStart();
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    widget.pointerLock?.release(event.pointer);
    _guard?.cancel();
    if (_pastGuard) {
      widget.onPressEnd();
    } else {
      widget.onPressCancel(); // mis-tap: discard silently
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    widget.pointerLock?.release(event.pointer);
    _guard?.cancel();
    _givenUp()();
  }

  /// What a hold that ended without a release calls.
  VoidCallback _givenUp() => _pastGuard
      ? widget.onPressInterrupted ?? widget.controller.interrupt
      : widget.onPressCancel;

  @override
  void dispose() {
    _guard?.cancel();
    // Disposed mid-hold (e.g. voice input toggled off during dictation):
    // end the session explicitly — the pointer up/cancel will never come.
    // After this frame: the listeners cannot rebuild during a dispose.
    if (_pointer != null) {
      widget.pointerLock?.release(_pointer!);
      scheduleMicrotask(_givenUp());
    }
    widget.controller.removeListener(_syncPulse);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = widget.ai ? scheme.tertiary : scheme.error;
    final onAccent = widget.ai ? scheme.onTertiary : scheme.onError;
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, _pulse]),
      builder: (context, _) {
        final state = widget.controller.state;
        final listening = state == VoiceInputState.listening;
        final errored = state == VoiceInputState.error;
        final processing = state == VoiceInputState.processing;
        final filled = listening || errored;
        final pad = (widget.height - 12).clamp(36.0, 48.0);
        return Listener(
          key: Key(widget.ai ? 'ai-voice-input-button' : 'voice-input-button'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: SizedBox(
            width: 60,
            height: widget.height,
            child: Center(
              child: Container(
                key: const Key('ptt-glow'),
                width: 48,
                height: pad,
                decoration: BoxDecoration(
                  color: filled ? accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: listening
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.55),
                            blurRadius: 6 + 14 * _pulse.value,
                            spreadRadius: 1 + 2 * _pulse.value,
                          ),
                        ]
                      : null,
                ),
                alignment: Alignment.center,
                child: processing
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: accent,
                        ),
                      )
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 260),
                        switchInCurve: Curves.easeOutBack,
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(
                              scale: animation,
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            ),
                        child: widget.thinking
                            ? const AiSparkles(
                                key: ValueKey('thinking'),
                                size: 24,
                                animate: true,
                              )
                            : widget.ai
                            ? AiSparkles(
                                key: const ValueKey('ai'),
                                size: 26,
                                color: filled ? onAccent : scheme.tertiary,
                              )
                            : Icon(
                                Icons.mic,
                                key: const ValueKey('mic'),
                                size: 26,
                                color: filled ? onAccent : scheme.onSurface,
                              ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
