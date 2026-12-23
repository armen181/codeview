import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/ai/voice_edit_flow.dart';

/// What the assistant bubble next to the PTT dock is showing.
enum AiBubbleKind { hidden, thinking, proposal, question, toast }

/// A short-lived message (applied / undone / cancelled / no changes).
class AiBubbleToast {
  const AiBubbleToast(
    this.message, {
    required this.icon,
    this.onUndo,
    this.onInsert,
  });

  final String message;
  final IconData icon;

  /// When set, the toast offers Undo.
  final VoidCallback? onUndo;

  /// When set, the toast offers to insert the dictation as plain text.
  final VoidCallback? onInsert;
}

/// State machine behind the assistant bubble (no UI): the AI flow drives
/// it (thinking → card / toast), the bubble widget renders it, and the
/// user's taps or spoken replies resolve the pending decision.
///
/// A pending decision is ALWAYS completed — by a tap, a voice reply, a
/// newer card, [dismiss] or [dispose] — so the flow never hangs.
class AiBubbleController extends ChangeNotifier {
  AiBubbleController({this.toastDuration = const Duration(seconds: 5)});

  /// How long a toast stays before the bubble collapses into the dock.
  final Duration toastDuration;

  /// Set by the bubble when a screen reader (or a switch) is in use: Undo
  /// is hard to reach in a few seconds then.
  bool slowReader = false;

  /// [toastDuration], or longer for a [slowReader].
  Duration get toastTime => slowReader ? toastDuration * 6 : toastDuration;

  /// How long the pill waits after an analysis for the card/toast to
  /// replace it in place (a morph) before folding away on its own.
  static const Duration handoff = Duration(milliseconds: 400);

  AiBubbleKind _kind = AiBubbleKind.hidden;
  DateTime? _thinkingSince;
  AiEditPreview? _preview;
  Completer<AiEditPopupResult>? _pending;
  AiBubbleToast? _toast;
  Timer? _toastTimer;
  Timer? _handoffTimer;
  bool _analysisRunning = false;
  bool _disposed = false;

  /// Every AI flow gets its own id: a cancel/dismiss drops exactly that
  /// flow — never the one the user starts right after.
  int _flowSeq = 0;
  int _currentFlow = 0;
  final Set<int> _cancelledFlows = {};
  VoidCallback? _insertAsText;

  AiBubbleKind get kind => _kind;

  /// An analysis is running (the dock's AI icon animates).
  bool get isThinking => _kind == AiBubbleKind.thinking && _analysisRunning;
  DateTime? get thinkingSince => _thinkingSince;
  AiEditPreview? get preview => _preview;
  AiBubbleToast? get toast => _toast;

  /// A card is waiting: the next dictation answers / refines it.
  bool get awaitingVoice => _pending != null;

  /// Starts a new AI flow and returns its id (pass it to
  /// [startThinking], [stopThinking] and [isCancelled]). [insertAsText]
  /// inserts the flow's dictation as it is: offered when the user cancels
  /// the flow, so that what was said is not lost.
  int beginFlow({VoidCallback? insertAsText}) {
    _insertAsText = insertAsText;
    return _currentFlow = ++_flowSeq;
  }

  /// True when [flow]'s result must be dropped: it was cancelled or
  /// dismissed, a newer flow replaced it, or the bubble is gone.
  bool isCancelled(int flow) =>
      _disposed || flow != _currentFlow || _cancelledFlows.contains(flow);

  void startThinking([int? flow]) {
    if (flow != null && flow != _currentFlow) return;
    _handoffTimer?.cancel();
    _analysisRunning = true;
    if (_kind != AiBubbleKind.thinking) _thinkingSince = DateTime.now();
    _set(AiBubbleKind.thinking);
  }

  /// [flow]'s analysis returned. The pill stays for [handoff] so the card
  /// or toast that follows MORPHS out of it; with nothing to follow (an
  /// error) it folds away. A stale flow never touches the current pill.
  void stopThinking([int? flow]) {
    if (flow != null && flow != _currentFlow) return;
    _analysisRunning = false;
    if (_kind != AiBubbleKind.thinking) return;
    _handoffTimer?.cancel();
    _handoffTimer = Timer(handoff, () {
      if (_kind == AiBubbleKind.thinking && !_analysisRunning) {
        _set(AiBubbleKind.hidden);
      }
    });
    if (!_disposed) notifyListeners(); // the dock stops animating
  }

  /// Tap on the thinking pill: the running analysis is dropped when it
  /// returns (see [isCancelled]).
  void cancel() {
    if (!isThinking) return;
    _cancelledFlows.add(_currentFlow);
    _analysisRunning = false;
    final insert = _insertAsText;
    showToast(
      'Cancelled',
      icon: Icons.close_rounded,
      onInsert: insert == null
          ? null
          : () {
              _set(AiBubbleKind.hidden);
              insert();
            },
    );
  }

  /// Shows a proposal or a question and resolves with the user's
  /// decision.
  Future<AiEditPopupResult> present(AiEditPreview preview) {
    if (_disposed) return Future.value(const AiEditCancel());
    _completePending(const AiEditCancel());
    final pending = Completer<AiEditPopupResult>();
    _pending = pending;
    _preview = preview;
    _set(
      preview.outcome.needsClarification
          ? AiBubbleKind.question
          : AiBubbleKind.proposal,
    );
    return pending.future;
  }

  /// Resolves the open card with [result] and collapses it.
  void decide(AiEditPopupResult result) {
    _preview = null;
    _set(AiBubbleKind.hidden);
    _completePending(result);
  }

  /// A dictation while a card is open: answers a question, refines a
  /// proposal. [insertAsText] inserts it as it is (see [beginFlow]): it is
  /// what a cancel from here on would lose.
  void voiceReply(String text, {VoidCallback? insertAsText}) {
    if (insertAsText != null) _insertAsText = insertAsText;
    if (_kind == AiBubbleKind.question) {
      decide(AiEditClarifyAnswer(text));
    } else if (_kind == AiBubbleKind.proposal) {
      decide(AiEditRefine(text));
    }
  }

  void showToast(
    String message, {
    IconData icon = Icons.check_circle_rounded,
    VoidCallback? onUndo,
    VoidCallback? onInsert,
  }) {
    if (_disposed) return;
    _toast = AiBubbleToast(
      message,
      icon: icon,
      onUndo: onUndo,
      onInsert: onInsert,
    );
    _set(AiBubbleKind.toast);
    _toastTimer = Timer(toastTime, () {
      if (_kind == AiBubbleKind.toast) _set(AiBubbleKind.hidden);
    });
  }

  /// Closes whatever is shown (e.g. server switch); an open card resolves
  /// as cancelled and a running analysis is dropped silently when it
  /// returns (it must never land in another server's composer).
  void dismiss() {
    if (isThinking) _cancelledFlows.add(_currentFlow);
    _analysisRunning = false;
    _preview = null;
    _set(AiBubbleKind.hidden);
    _completePending(const AiEditCancel());
  }

  void _completePending(AiEditPopupResult result) {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete(result);
  }

  void _set(AiBubbleKind kind) {
    _toastTimer?.cancel(); // showToast arms a fresh one after this
    if (kind != AiBubbleKind.thinking) _handoffTimer?.cancel();
    _kind = kind;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelledFlows.add(_currentFlow);
    _toastTimer?.cancel();
    _handoffTimer?.cancel();
    _completePending(const AiEditCancel());
    super.dispose();
  }
}
