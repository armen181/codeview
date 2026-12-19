import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/speech/speech_service.dart';

/// Push-to-talk button states.
enum VoiceInputState { idle, listening, processing, error }

/// What a completed dictation should do with the recognized text.
///
/// - [dictate]: plain insert — never route through the AI editor.
/// - [aiEdit]: force the AI editing flow (fix/rewrite the composer text).
/// - [smart]: the single-button behavior — AI edit when the composer
///   already contains text, plain insert otherwise.
enum PttMode { dictate, aiEdit, smart }

/// Whether a completed dictation in [mode] should be routed to the AI
/// editor instead of being inserted plainly.
///
/// [dictate] never routes (the AI button owns AI edits); [aiEdit] and
/// [smart] route when the assistant is enabled.
bool shouldRouteToAi({required PttMode mode, required bool aiEnabled}) =>
    switch (mode) {
      PttMode.dictate => false,
      PttMode.aiEdit || PttMode.smart => aiEnabled,
    };

/// Maps native error codes to user-facing messages.
String voiceErrorMessage(String? code) {
  switch (code) {
    case 'permission':
      return 'Microphone permission denied — allow it in system settings.';
    case 'unavailable':
      return 'Speech recognition is not available on this device.';
    case 'network':
      return 'Speech service unreachable — check the connection or enable '
          'offline recognition in Settings.';
    case 'no-match':
      return 'No speech detected. Try again.';
    case 'timeout':
      return 'Speech recognition timed out.';
    case 'busy':
      return 'Speech recognizer is busy. Try again.';
    case 'no-composer':
      return 'OpenCode chat input not found — open a chat session first.';
    case 'insert-failed':
      return 'Could not insert the recognized text.';
    case 'language-not-supported':
    case 'language-unavailable':
      return 'This language is not available for recognition — try '
          'selecting another language.';
    default:
      return 'Speech recognition failed${code == null ? '' : ' ($code)'}.';
  }
}

/// Orchestrates the push-to-talk flow: press -> listen, release -> insert.
///
/// Owns the state machine (idle -> listening -> processing -> idle/error),
/// the permission/availability pre-checks and the insertion into the
/// webview via the injected [evaluate] callback (which runs the script on
/// the active server's page).
class SpeechController extends ChangeNotifier {
  SpeechController({
    required this.service,
    required this.evaluate,
    this.pageProfile,
    this.processResult,
    this.onError,
    this.previewLinger = const Duration(milliseconds: 1500),
  }) {
    _subscription = service.events.listen(_onEvent);
  }

  /// How long the live preview keeps the final text once a session has
  /// ended (inserted, cancelled or failed) before it clears and fades out.
  final Duration previewLinger;
  Timer? _previewClearTimer;

  final SpeechService service;
  final Future<bool> Function(String script) evaluate;

  /// The active page's profile (where its chat composer is and how it
  /// takes text), for the plain insert; opencode's when not given.
  final PageProfile? Function()? pageProfile;

  /// Optional override for the default insert behavior: when set, the
  /// recognized text is handed to this callback instead of being inserted
  /// directly (the AI editing flow routes through it). The [PttMode] of
  /// the session that produced the text is passed along so the caller can
  /// decide between plain insert and an AI edit.
  final Future<bool> Function(
    String text,
    bool autoFocus,
    bool autoSend,
    PttMode mode,
  )?
  processResult;
  final void Function(String message)? onError;

  late final StreamSubscription<SpeechEvent> _subscription;
  VoiceInputState _state = VoiceInputState.idle;
  String? _previewText;
  bool _starting = false;
  bool _pendingStop = false;
  bool _cancelled = false;
  Timer? _errorResetTimer;

  VoiceInputState get state => _state;

  /// Live text for the preview window: the latest partial while
  /// listening, the final recognized text after the result.
  String? get previewText => _previewText;

  @override
  void dispose() {
    _errorResetTimer?.cancel();
    _previewClearTimer?.cancel();
    _subscription.cancel();
    service.done();
    super.dispose();
  }

  /// Press-and-hold start. Idempotent while already listening/processing.
  Future<void> start({
    required bool autoFocus,
    required bool autoSend,
    List<String> languages = const [],
    PttMode mode = PttMode.smart,
  }) async {
    if (_state != VoiceInputState.idle || _starting) return;
    _starting = true;
    _pendingStop = false;
    _cancelled = false;
    _mode = mode;
    _previewText = null;
    try {
      if (!await service.isAvailable()) {
        _fail('unavailable');
        return;
      }
      if (!await service.requestPermission()) {
        _fail('permission');
        return;
      }
      final result = await service.start(languages: languages);
      if (!result.ok) {
        _fail(result.errorCode);
        return;
      }
      if (_pendingStop) {
        // Released before recognition actually started — abort silently.
        _pendingStop = false;
        _cancelled = true;
        await service.stop();
        return;
      }
      _autoFocus = autoFocus;
      _autoSend = autoSend;
      _setState(VoiceInputState.listening);
    } finally {
      _starting = false;
    }
  }

  /// Release: stop listening; the final result is inserted when it lands.
  Future<void> stop() async {
    _pendingStop = true;
    if (_state == VoiceInputState.listening) {
      await service.stop();
    }
  }

  /// The gesture was cancelled (finger moved away, mis-tap) — discard the
  /// result. Also aborts a start still in flight (the platform start has
  /// not returned yet), or the session would carry on into 'listening'
  /// with nobody holding the button.
  Future<void> cancel() async {
    _cancelled = true;
    _pendingStop = true;
    if (_state == VoiceInputState.listening) {
      await service.stop();
    }
  }

  bool _autoFocus = true;
  bool _autoSend = false;
  PttMode _mode = PttMode.smart;

  void _onEvent(SpeechEvent event) {
    switch (event.type) {
      case SpeechEventType.listening:
        _setState(VoiceInputState.listening);
        break;
      case SpeechEventType.retrying:
        // Offline -> online fallback happened natively; stay listening.
        _errorResetTimer?.cancel();
        _setState(VoiceInputState.listening);
        break;
      case SpeechEventType.partial:
        _previewText = event.text;
        notifyListeners();
        break;
      case SpeechEventType.result:
        _handleResult(event.text ?? '');
        break;
      case SpeechEventType.error:
        _handleError(event.errorCode);
        break;
    }
  }

  PageProfile get _profile => pageProfile?.call() ?? kOpencodeProfile;

  Future<void> _handleResult(String text) async {
    try {
      if (_cancelled || text.trim().isEmpty) {
        if (text.trim().isEmpty && !_cancelled) {
          _fail('no-match');
        }
        return;
      }
      _previewText = text;
      _setState(VoiceInputState.processing);
      bool ok;
      try {
        ok = processResult != null
            ? await processResult!(text, _autoFocus, _autoSend, _mode)
            : await evaluate(
                buildInsertScript(
                  text: text,
                  keepFocus: _autoFocus,
                  autoSend: _autoSend,
                  composerSelector: _profile.composerSelector,
                  editorHandlesInput: _profile.editorHandlesInput,
                ),
              );
      } catch (_) {
        // Safety net: the AI flow reports its own errors, but an
        // unexpected exception (e.g. a disposed context while the
        // confirmation popup is open) must not become an uncaught error.
        ok = false;
      }
      if (!ok) _fail('insert-failed');
    } finally {
      // The keyboard may behave normally again once insertion is done.
      await service.done();
      if (_state != VoiceInputState.error) _setState(VoiceInputState.idle);
    }
  }

  void _handleError(String? code) {
    if (_cancelled) {
      // A cancelled session's error is expected — just reset quietly.
      service.done();
      _setState(VoiceInputState.idle);
      return;
    }
    _fail(code);
  }

  void _fail(String? code) {
    _errorResetTimer?.cancel();
    _setState(VoiceInputState.error);
    onError?.call(voiceErrorMessage(code));
    // Drop back to idle shortly after, so the next press works.
    _errorResetTimer = Timer(const Duration(milliseconds: 2500), () {
      if (_state == VoiceInputState.error) _setState(VoiceInputState.idle);
    });
  }

  void _setState(VoiceInputState state) {
    if (_state == state) return;
    _state = state;
    // The session is over (any way): let the preview show the last text
    // briefly, then clear it. A new session cancels that.
    _previewClearTimer?.cancel();
    if ((state == VoiceInputState.idle || state == VoiceInputState.error) &&
        _previewText != null) {
      _previewClearTimer = Timer(previewLinger, () {
        if (_previewText == null) return;
        _previewText = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }
}
