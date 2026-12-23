import 'dart:async';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart';

import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/speech/recent_dictations.dart';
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
      return 'Speech service not reachable. Check the internet connection.';
    case 'no-match':
      return 'No speech detected. Try again.';
    case 'timeout':
      return 'Speech recognition timed out.';
    case 'busy':
      return 'Speech recognizer is busy. Try again.';
    case 'no-composer':
      return 'Chat input not found. Open a chat first.';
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

/// The language tag the speech service gets for [locale] ("uk-UA"). A
/// script ("zh-Hans-CN") is left out: the service does not know it.
String speechLanguageTag(Locale locale) {
  if (locale.languageCode == 'und') return 'en-US';
  final country = locale.countryCode ?? '';
  return country.isEmpty
      ? locale.languageCode
      : '${locale.languageCode}-$country';
}

/// Shown when the button is pressed while the last dictation is still being
/// recognized or inserted.
const String kStillWorkingMessage = 'Still working on your last dictation.';

/// Shown with the text of a dictation that ended without a release.
const String kInterruptedMessage =
    'Dictation interrupted. The text was not inserted.';

/// The same, for a hands-free dictation nobody ended.
const String kHandsFreeLimitMessage =
    'Hands-free dictation stopped by itself. The text was not inserted.';

/// The recording stopped by itself while the button was held.
const String kMicStoppedMessage =
    'The microphone stopped. The text was not inserted.';

/// The recording did not reach the speech service; it is still there.
const String kUnsentMessage =
    'No connection to the speech service. Your recording is kept.';

/// [DictationOffer.onRetry] after the recording was dropped.
const String kClipGoneMessage = 'The recording is no longer there.';

/// One press of the button, from the start to the inserted text.
class _Session {
  _Session(
    this.id, {
    required this.mode,
    required this.autoFocus,
    required this.autoSend,
  });

  final int id;
  final PttMode mode;
  final bool autoFocus;
  final bool autoSend;

  /// The native side was asked to start (so it must hear about a cancel).
  bool requested = false;

  /// Recording.
  bool listening = false;

  /// Released: the text is awaited or being inserted.
  bool released = false;

  /// Goes on without a finger on the button.
  bool handsFree = false;

  /// The languages it is recognized in.
  List<String> languages = const [];

  /// Ended by the system, not by the user: the text is only offered, with
  /// this message.
  String? interruptedMessage;
}

/// Orchestrates the push-to-talk flow: press -> listen, release -> insert.
///
/// Owns the state machine (idle -> listening -> processing -> idle/error),
/// the permission/availability pre-checks and the insertion into the
/// webview via the injected [evaluate] callback (which runs the script on
/// the active server's page).
///
/// One dictation at a time ([_session]); events of an earlier one are
/// ignored.
class SpeechController extends ChangeNotifier {
  SpeechController({
    required this.service,
    required this.evaluate,
    this.pageProfile,
    this.processResult,
    this.onError,
    this.onOffer,
    this.previewLinger = const Duration(milliseconds: 1500),
    this.insertTimeout = const Duration(seconds: 10),
    this.resultTimeout = const Duration(seconds: 75),
    this.handsFreeLimit = const Duration(minutes: 2),
    RecentDictations? recent,
    this.systemLocale,
  }) : recent = recent ?? RecentDictations() {
    _subscription = service.events.listen(_onEvent);
  }

  /// The phone's language (tests); the real one when not given.
  final Locale Function()? systemLocale;

  /// How long the live preview keeps the final text once a session has
  /// ended (inserted, cancelled or failed) before it clears and fades out.
  final Duration previewLinger;
  Timer? _previewClearTimer;

  /// A page that does not answer must not block the button.
  final Duration insertTimeout;

  /// From the release to the text. The native side gives up after a
  /// minute; this only covers it never saying so.
  final Duration resultTimeout;

  /// A forgotten hands-free dictation ends by itself.
  final Duration handsFreeLimit;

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

  /// A recognized text did not reach the chat input: show the message and
  /// let the user insert ([insertAsText]) or copy the text. Without this
  /// callback [onError] gets the message alone.
  final void Function(DictationOffer offer)? onOffer;

  /// The last recognized texts, whatever became of them.
  final RecentDictations recent;

  late final StreamSubscription<SpeechEvent> _subscription;
  VoiceInputState _state = VoiceInputState.idle;
  String? _previewText;
  _Session? _session;
  PttMode? _mode;
  int _lastSessionId = 0;
  bool _disposed = false;
  Timer? _errorResetTimer;
  Timer? _resultTimer;
  Timer? _handsFreeTimer;

  VoiceInputState get state => _state;

  /// Which button [state] is about; null when idle.
  PttMode? get activeMode => _state == VoiceInputState.idle ? null : _mode;

  /// How loud it is right now, 0 to 1 (0 when not listening). Apart from
  /// the controller's own listeners: it changes ten times a second.
  ValueListenable<double> get level => _level;
  final ValueNotifier<double> _level = ValueNotifier(0);

  /// The dictation goes on without a finger on the button, until [stop].
  bool get handsFree {
    final session = _session;
    return session != null && session.handsFree && !session.released;
  }

  /// Whether a press starts a dictation now (false while one is recorded,
  /// recognized or inserted).
  bool get canStart => _session == null;

  /// Live text for the preview window: the latest partial while
  /// listening, the final recognized text after the result.
  String? get previewText => _previewText;

  @override
  void dispose() {
    _disposed = true;
    _errorResetTimer?.cancel();
    _previewClearTimer?.cancel();
    _resultTimer?.cancel();
    _handsFreeTimer?.cancel();
    _level.dispose();
    _subscription.cancel();
    final session = _session;
    _session = null;
    if (session != null && session.requested) service.cancel(session.id);
    service.done();
    super.dispose();
  }

  /// Press-and-hold start. Nothing happens while already listening; while
  /// the last dictation is still being worked on, [onError] says so.
  /// [languages]: the first one counts; none = the phone's language.
  /// [preview]: show the text while listening (see [previewText]).
  Future<void> start({
    required bool autoFocus,
    required bool autoSend,
    List<String> languages = const [],
    PttMode mode = PttMode.smart,
    bool preview = true,
  }) async {
    final running = _session;
    if (running != null) {
      if (running.released) onError?.call(kStillWorkingMessage);
      return;
    }
    final session = _session = _Session(
      ++_lastSessionId,
      mode: mode,
      autoFocus: autoFocus,
      autoSend: autoSend,
    );
    _mode = mode;
    _errorResetTimer?.cancel();
    _previewText = null;
    _setState(VoiceInputState.idle);
    // After every wait: released or cancelled meanwhile = nothing to do.
    if (!await service.isAvailable()) {
      if (_session == session) _fail('unavailable');
      return;
    }
    if (_session != session) return;
    if (!await service.requestPermission()) {
      if (_session == session) _fail('permission');
      return;
    }
    if (_session != session) return;
    session.requested = true;
    session.languages = languages.isNotEmpty
        ? languages
        : [
            speechLanguageTag(
              systemLocale?.call() ?? PlatformDispatcher.instance.locale,
            ),
          ];
    final result = await service.start(
      session: session.id,
      languages: session.languages,
      preview: preview,
    );
    if (_session != session || session.released) return;
    if (!result.ok) {
      _fail(result.errorCode);
      return;
    }
    session.listening = true;
    _setState(VoiceInputState.listening);
  }

  /// Keeps the running dictation going when the finger is lifted; [stop]
  /// ends it, [interrupt] or [handsFreeLimit] at the latest.
  void lockHandsFree() {
    final session = _session;
    if (session == null || session.released || session.handsFree) return;
    session.handsFree = true;
    _handsFreeTimer = Timer(
      handsFreeLimit,
      () => interrupt(kHandsFreeLimitMessage),
    );
    notifyListeners();
  }

  /// The recording is over (any way).
  void _endRecording() {
    _handsFreeTimer?.cancel();
    if (!_disposed) _level.value = 0;
  }

  /// Release: stop listening; the final result is inserted when it lands.
  Future<void> stop() async {
    final session = _session;
    if (session == null || session.released) return;
    // Released before the recording began (e.g. during the permission
    // question): there is nothing to recognize.
    if (!session.listening) return cancel();
    session.released = true;
    _endRecording();
    _awaitResult(session);
    await service.stop(session.id);
  }

  void _awaitResult(_Session session) {
    _setState(VoiceInputState.processing);
    _resultTimer?.cancel();
    _resultTimer = Timer(resultTimeout, () {
      if (_session != session) return;
      service.cancel(session.id);
      _fail('timeout');
    });
  }

  /// The recording of [lost] did not get through. What the preview knew of
  /// it is offered, and to send it again.
  void _offerRetry(_Session lost) {
    final soFar = _previewText ?? '';
    recent.add(soFar);
    _fail(
      'network',
      text: soFar,
      message: kUnsentMessage,
      onRetry: () => _retry(lost),
    );
  }

  Future<void> _retry(_Session lost) async {
    if (_disposed) return;
    final running = _session;
    if (running != null) {
      if (running.released) onError?.call(kStillWorkingMessage);
      return;
    }
    final session = _session =
        _Session(
            ++_lastSessionId,
            mode: lost.mode,
            autoFocus: lost.autoFocus,
            autoSend: lost.autoSend,
          )
          ..requested = true
          ..released = true
          ..languages = lost.languages
          ..interruptedMessage = lost.interruptedMessage;
    _mode = session.mode;
    _errorResetTimer?.cancel();
    _previewText = null;
    _awaitResult(session);
    if (await service.retry(session.id, session.languages)) return;
    if (_session != session) return;
    _resultTimer?.cancel();
    _session = null;
    _setState(VoiceInputState.idle);
    onError?.call(kClipGoneMessage);
  }

  /// The gesture was cancelled (a mis-tap): the dictation is thrown away
  /// and the button is free again at once. Does nothing after the release:
  /// a stray touch must not lose the last dictation.
  Future<void> cancel() async {
    final session = _session;
    if (session == null || session.released) return;
    _session = null;
    _endRecording();
    final cancelled = session.requested ? service.cancel(session.id) : null;
    _setState(VoiceInputState.idle);
    await cancelled;
  }

  /// The hold ended without a release: the system took the touch away, or
  /// the app went to the background. What was said is recognized and then
  /// offered ([onOffer]) with [message], not inserted or sent.
  Future<void> interrupt([String message = kInterruptedMessage]) async {
    final session = _session;
    if (session == null || session.released) return;
    session.interruptedMessage = message;
    await stop();
  }

  /// Hands [text] back to the user with [message] (see [onOffer]).
  void offer(String text, String message, {void Function()? onRetry}) {
    if (_disposed) return;
    final onOffer = this.onOffer;
    if (onOffer != null) {
      onOffer(DictationOffer(text: text, message: message, onRetry: onRetry));
    } else {
      onError?.call(message);
    }
  }

  /// Inserts a text the user picked (an [offer] or a [recent] one) as it
  /// is: no AI, and never sent by itself. Says so when it did not work.
  Future<bool> insertAsText(String text, {bool autoFocus = false}) async {
    final failure = await _guarded(
      () => _insertPlain(text, autoFocus: autoFocus, autoSend: false),
    );
    if (failure != null) offer(text, voiceErrorMessage(failure));
    return failure == null;
  }

  void _onEvent(SpeechEvent event) {
    final session = _session;
    if (session == null) return;
    if (event.session != null && event.session != session.id) return;
    switch (event.type) {
      case SpeechEventType.listening:
      case SpeechEventType.retrying:
        if (!session.released) _setState(VoiceInputState.listening);
        break;
      case SpeechEventType.level:
        if (!session.released) _level.value = event.level!.clamp(0, 1);
        break;
      case SpeechEventType.partial:
        _previewText = event.text;
        notifyListeners();
        break;
      case SpeechEventType.result:
        _handleResult(session, event.text ?? '');
        break;
      case SpeechEventType.error:
        _resultTimer?.cancel();
        // Recorded, but not recognized: the native side has the recording.
        final unsent =
            event.errorCode == 'network' || event.errorCode == 'timeout';
        if (session.released && unsent) {
          _offerRetry(session);
        } else {
          _fail(event.errorCode);
        }
        break;
    }
  }

  PageProfile get _profile => pageProfile?.call() ?? kOpencodeProfile;

  Future<void> _handleResult(_Session session, String text) async {
    // Nobody ended it: nothing goes into the page under a held finger.
    if (!session.released) session.interruptedMessage ??= kMicStoppedMessage;
    session.released = true;
    _endRecording();
    _resultTimer?.cancel();
    String? failure;
    if (text.trim().isEmpty) {
      failure = 'no-match';
    } else {
      recent.add(text);
      _previewText = text;
      _setState(VoiceInputState.processing);
      if (session.interruptedMessage == null) {
        failure = await _guarded(() => _insert(session, text));
      }
    }
    if (_session != session) return; // disposed meanwhile
    // The keyboard may behave normally again once insertion is done.
    unawaited(service.done());
    if (failure != null) {
      _fail(failure, text: text);
    } else {
      _session = null;
      _setState(VoiceInputState.idle);
      final message = session.interruptedMessage;
      if (message != null) offer(text, message);
    }
  }

  /// Puts [text] where it belongs.
  Future<bool> _insert(_Session session, String text) {
    final processResult = this.processResult;
    return processResult != null
        ? processResult(text, session.autoFocus, session.autoSend, session.mode)
        : _insertPlain(
            text,
            autoFocus: session.autoFocus,
            autoSend: session.autoSend,
          );
  }

  Future<bool> _insertPlain(
    String text, {
    required bool autoFocus,
    required bool autoSend,
  }) => evaluate(
    buildInsertScript(
      text: text,
      keepFocus: autoFocus,
      autoSend: autoSend,
      composerSelector: _profile.composerSelector,
      editorHandlesInput: _profile.editorHandlesInput,
    ),
  );

  /// Runs an insert, with a limit; returns an error code when it failed.
  Future<String?> _guarded(Future<bool> Function() insert) async {
    try {
      return await insert().timeout(insertTimeout) ? null : 'insert-failed';
    } on InsertFailure catch (e) {
      return e.reason == 'no-composer' ? 'no-composer' : 'insert-failed';
    } catch (_) {
      // Safety net: the AI flow reports its own errors, but an
      // unexpected exception (e.g. a disposed context while the
      // confirmation popup is open) must not become an uncaught error.
      return 'insert-failed';
    }
  }

  /// Ends the session with an error; a recognized [text] is offered, and
  /// [onRetry].
  void _fail(
    String? code, {
    String text = '',
    String? message,
    void Function()? onRetry,
  }) {
    _session = null;
    _endRecording();
    _errorResetTimer?.cancel();
    _setState(VoiceInputState.error);
    final says = message ?? voiceErrorMessage(code);
    text.trim().isEmpty && onRetry == null
        ? onError?.call(says)
        : offer(text, says, onRetry: onRetry);
    // Drop back to idle shortly after (a press before that works too).
    _errorResetTimer = Timer(const Duration(milliseconds: 2500), () {
      if (_state == VoiceInputState.error) _setState(VoiceInputState.idle);
    });
  }

  void _setState(VoiceInputState state) {
    if (_state == state || _disposed) return;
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
