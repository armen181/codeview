import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/widgets/ai_sparkles.dart';
import 'package:codeview/widgets/motion.dart';

/// A press released sooner than this is a mis-tap: the PTT session is
/// cancelled silently instead of ending (no "No speech detected").
const Duration kPttQuickTapGuard = Duration(milliseconds: 300);

/// Sliding this far up while holding keeps the dictation going hands-free.
const double kPttLockDistance = 72;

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
/// Hands-free: sliding straight up by [kPttLockDistance] while holding locks
/// the dictation (the glyph turns into a padlock on the way, then into a
/// stop sign); the finger may go, and the next touch ends it.
///
/// Drawn as a dock segment (no circle): transparent at rest so the dock's
/// panel shows through; while listening a rounded pad fills with the
/// accent colour and a soft glow pulses around it. Visual state follows
/// the [controller], but only for a dictation started with this segment:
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
  late final Animation<double> _glow = _pulse.drive(
    Tween(begin: 0.35, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)),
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
  Offset _downAt = Offset.zero;

  /// The finger is on its way up to the hands-free lock.
  bool _locking = false;

  /// This touch ended a hands-free dictation; its release means nothing.
  bool _finishing = false;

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
  }

  /// The controller's state as far as it is about this segment.
  VoiceInputState get _state {
    final aiActive = widget.controller.activeMode == PttMode.aiEdit;
    return aiActive == widget.ai
        ? widget.controller.state
        : VoiceInputState.idle;
  }

  void _syncPulse() {
    if (_state != VoiceInputState.listening) {
      _pulse
        ..stop()
        ..value = 0;
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _pulse
        ..stop()
        ..value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_pointer != null) return; // ignore extra fingers
    if (!(widget.pointerLock?.claim(event.pointer) ?? true)) return;
    _pointer = event.pointer;
    _finishing = widget.controller.handsFree;
    if (_finishing) {
      widget.onPressEnd();
      return;
    }
    _downAt = event.position;
    _pastGuard = false;
    _guard?.cancel();
    _guard = Timer(kPttQuickTapGuard, () => _pastGuard = true);
    widget.onPressStart();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || _finishing) return;
    if (!_pastGuard || widget.controller.handsFree) return;
    final moved = event.position - _downAt;
    final up = moved.dx.abs() < -moved.dy ? -moved.dy : 0.0;
    if (up >= kPttLockDistance) widget.controller.lockHandsFree();
    final locking = up >= kPttLockDistance / 3;
    if (locking != _locking) setState(() => _locking = locking);
  }

  /// The finger is gone; true when the dictation goes on without it, or
  /// had ended with the touch.
  bool _letGo(int pointer) {
    _pointer = null;
    widget.pointerLock?.release(pointer);
    _guard?.cancel();
    if (_locking) setState(() => _locking = false);
    return _finishing || widget.controller.handsFree;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer || _letGo(event.pointer)) return;
    if (_pastGuard) {
      widget.onPressEnd();
    } else {
      widget.onPressCancel(); // mis-tap: discard silently
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer || _letGo(event.pointer)) return;
    _givenUp()();
  }

  /// What a hold that ended without a release calls.
  VoidCallback _givenUp() => _pastGuard
      ? widget.onPressInterrupted ?? widget.controller.interrupt
      : widget.onPressCancel;

  /// A tap by a screen reader, a switch or voice control: these cannot
  /// hold a button, so one tap starts and the next one ends.
  void _onAssistiveTap() {
    if (_state == VoiceInputState.listening) {
      widget.onPressEnd();
    } else {
      widget.onPressStart();
      widget.controller.lockHandsFree();
    }
  }

  @override
  void dispose() {
    _guard?.cancel();
    // Disposed mid-hold (e.g. voice input toggled off during dictation):
    // end the session explicitly — the pointer up/cancel will never come.
    // After this frame: the listeners cannot rebuild during a dispose.
    if (_pointer != null) {
      widget.pointerLock?.release(_pointer!);
      if (!_finishing && !widget.controller.handsFree) {
        scheduleMicrotask(_givenUp());
      }
    }
    widget.controller.removeListener(_syncPulse);
    _pulse.dispose();
    super.dispose();
  }

  /// What a screen reader says; a double tap starts and ends a dictation.
  String get _label => switch (_state) {
    VoiceInputState.listening => 'Stop listening',
    VoiceInputState.processing => 'Recognizing',
    VoiceInputState.error => 'Dictation failed. Try again',
    VoiceInputState.idle when widget.thinking => 'The AI is working',
    VoiceInputState.idle => widget.ai ? 'Edit with AI by voice' : 'Dictate',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = widget.ai ? scheme.tertiary : scheme.error;
    final onAccent = widget.ai ? scheme.onTertiary : scheme.onError;
    final still = MediaQuery.disableAnimationsOf(context);
    final change = motion(context, const Duration(milliseconds: 200));
    final pad = (widget.height - 12).clamp(36.0, 48.0);
    final corners = BorderRadius.circular(14);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = _state;
        final listening = state == VoiceInputState.listening;
        final filled = listening || state == VoiceInputState.error;
        return Semantics(
          container: true,
          button: true,
          label: _label,
          onTap: _onAssistiveTap,
          excludeSemantics: true,
          child: Listener(
            key: Key(
              widget.ai ? 'ai-voice-input-button' : 'voice-input-button',
            ),
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            child: SizedBox(
              width: 60,
              height: widget.height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // The glow is drawn once; only its opacity moves.
                  AnimatedOpacity(
                    opacity: listening ? 1 : 0,
                    duration: change,
                    child: FadeTransition(
                      key: const Key('ptt-glow'),
                      opacity: _glow,
                      child: RepaintBoundary(
                        child: Container(
                          width: 48,
                          height: pad,
                          decoration: BoxDecoration(
                            borderRadius: corners,
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.55),
                                blurRadius: 18,
                                spreadRadius: 3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!still) _levelRing(accent, corners, pad, listening),
                  AnimatedContainer(
                    key: const Key('ptt-pad'),
                    duration: change,
                    curve: Curves.easeOut,
                    width: 48,
                    height: pad,
                    decoration: BoxDecoration(
                      color: filled ? accent : accent.withValues(alpha: 0),
                      borderRadius: corners,
                    ),
                    alignment: Alignment.center,
                    child: AnimatedSwitcher(
                      duration: change,
                      switchInCurve: Curves.easeOutBack,
                      transitionBuilder: (child, animation) => ScaleTransition(
                        scale: animation,
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: _glyph(state, accent, onAccent, scheme),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// A ring that grows with the voice: the microphone does hear you.
  Widget _levelRing(
    Color accent,
    BorderRadius corners,
    double pad,
    bool listening,
  ) => ValueListenableBuilder<double>(
    valueListenable: widget.controller.level,
    builder: (context, level, ring) => AnimatedScale(
      key: const Key('ptt-level'),
      scale: listening ? 1 + 0.3 * level : 1,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: ring,
    ),
    child: AnimatedOpacity(
      opacity: listening ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      child: RepaintBoundary(
        child: Container(
          width: 48,
          height: pad,
          decoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(color: accent.withValues(alpha: 0.8), width: 2),
          ),
        ),
      ),
    ),
  );

  Widget _glyph(
    VoiceInputState state,
    Color accent,
    Color onAccent,
    ColorScheme scheme,
  ) {
    final filled =
        state == VoiceInputState.listening || state == VoiceInputState.error;
    if (state == VoiceInputState.processing) {
      return SizedBox(
        key: const ValueKey('busy'),
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: accent),
      );
    }
    if (state == VoiceInputState.listening &&
        (_locking || widget.controller.handsFree)) {
      return Icon(
        widget.controller.handsFree
            ? Icons.stop_rounded
            : Icons.lock_open_rounded,
        key: ValueKey(widget.controller.handsFree ? 'stop' : 'lock'),
        size: 26,
        color: onAccent,
      );
    }
    if (widget.thinking) {
      return const AiSparkles(
        key: ValueKey('thinking'),
        size: 24,
        animate: true,
      );
    }
    return widget.ai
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
          );
  }
}
