import 'dart:async';

import 'package:flutter/services.dart';

/// Events streamed from the native speech recognizer to Dart.
enum SpeechEventType {
  listening,
  partial,

  /// How loud it is ([SpeechEvent.level]), about ten times a second.
  level,
  result,
  error,

  /// The native side restarted the session (offline -> online fallback);
  /// the UI should show the listening state again without any error.
  retrying,
}

class SpeechEvent {
  const SpeechEvent.listening({this.session})
    : type = SpeechEventType.listening,
      text = null,
      level = null,
      errorCode = null;

  const SpeechEvent.retrying({this.session})
    : type = SpeechEventType.retrying,
      text = null,
      level = null,
      errorCode = null;

  const SpeechEvent.partial(this.text, {this.session})
    : type = SpeechEventType.partial,
      level = null,
      errorCode = null;

  const SpeechEvent.result(this.text, {this.session})
    : type = SpeechEventType.result,
      level = null,
      errorCode = null;

  const SpeechEvent.error(this.errorCode, {this.session})
    : type = SpeechEventType.error,
      level = null,
      text = null;

  const SpeechEvent.level(double this.level, {this.session})
    : type = SpeechEventType.level,
      text = null,
      errorCode = null;

  final SpeechEventType type;

  /// The [SpeechService.start] call this belongs to; null = the current one.
  final int? session;

  /// Recognized text (partial/result) or null.
  final String? text;

  /// Loudness from 0 (silence) to 1, or null.
  final double? level;

  /// Machine error code ('permission', 'network', 'no-match', 'timeout',
  /// 'busy', 'unavailable', ...) or null.
  final String? errorCode;
}

/// Outcome of [SpeechService.start].
class SpeechStartResult {
  const SpeechStartResult.ok() : ok = true, errorCode = null;

  const SpeechStartResult.failed(this.errorCode) : ok = false;

  final bool ok;
  final String? errorCode;
}

/// Push-to-talk speech recognition, abstracted so widget tests can inject
/// a fake.
abstract class SpeechService {
  /// True when the device has a speech recognizer at all.
  Future<bool> isAvailable();

  /// Ensures the RECORD_AUDIO permission; returns true when granted.
  Future<bool> requestPermission();

  /// Starts listening (ONLINE — recognition goes to Google's free
  /// speech endpoints, no local models). The session streams [events],
  /// marked with its [session] id, and ends with ONE `result` or `error`
  /// event. [languages] selects the recognition language (first entry
  /// wins). [preview] asks for `partial` events while listening; without it
  /// nothing is sent until [stop].
  Future<SpeechStartResult> start({
    required int session,
    List<String> languages = const [],
    bool preview = true,
  });

  /// Stops listening; the final result arrives via [events].
  Future<void> stop(int session);

  /// Sends the last recording that did not get through (`network` or
  /// `timeout` error) once more, as [session]: its `result` or `error`
  /// follows. False when it is gone: it is kept in memory until the next
  /// [start].
  Future<bool> retry(int session, List<String> languages);

  /// Throws the dictation away: the microphone goes off, nothing is sent
  /// and no event follows.
  Future<void> cancel(int session);

  /// Signals the native side that the recognized text has been handled —
  /// only then may the keyboard behave normally again.
  Future<void> done();

  /// BCP-47 code -> English display name for every language the device
  /// recognizer supports (empty map when unavailable).
  Future<Map<String, String>> supportedLanguages();

  /// Plays the short press/release feedback click at [volume] (0..1).
  Future<void> playClick(double volume);

  Stream<SpeechEvent> get events;
}

/// Real implementation backed by the `codeview/speech` MethodChannel
/// (see MainActivity.kt). Native -> Dart events travel on the same channel.
///
/// The channel can have only ONE Dart-side handler and every instance must
/// observe the same native events (the settings screen queries languages
/// with its own instance while HomeScreen listens for recognition events),
/// so the handler and the event stream are process-wide singletons.
class NativeSpeechService implements SpeechService {
  NativeSpeechService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('codeview/speech') {
    if (!_handlerRegistered) {
      _handlerRegistered = true;
      _channel.setMethodCallHandler(_onMethodCall);
    }
  }

  final MethodChannel _channel;

  static final _events = StreamController<SpeechEvent>.broadcast();
  static bool _handlerRegistered = false;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  static Future<dynamic> _onMethodCall(MethodCall call) async {
    // {session, value}; a plain value belongs to the current session.
    final (session, value) = switch (call.arguments) {
      {'session': final int id, 'value': final Object? value} => (id, value),
      final plain => (null, plain),
    };
    final text = value is String ? value : null;
    switch (call.method) {
      case 'onListening':
        _events.add(SpeechEvent.listening(session: session));
        break;
      case 'onRetrying':
        _events.add(SpeechEvent.retrying(session: session));
        break;
      case 'onLevel':
        if (value is num) {
          _events.add(SpeechEvent.level(value.toDouble(), session: session));
        }
        break;
      case 'onPartial':
        _events.add(SpeechEvent.partial(text, session: session));
        break;
      case 'onResult':
        _events.add(SpeechEvent.result(text ?? '', session: session));
        break;
      case 'onError':
        _events.add(SpeechEvent.error(text ?? 'unknown', session: session));
        break;
    }
    return null;
  }

  @override
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<SpeechStartResult> start({
    required int session,
    List<String> languages = const [],
    bool preview = true,
  }) async {
    try {
      final data = await _channel.invokeMethod<Map<Object?, Object?>>('start', {
        'session': session,
        'languages': languages,
        'preview': preview,
      });
      final ok = data?['ok'] == true;
      return ok
          ? const SpeechStartResult.ok()
          : SpeechStartResult.failed(data?['error'] as String? ?? 'unknown');
    } on PlatformException {
      return const SpeechStartResult.failed('unknown');
    } catch (_) {
      return const SpeechStartResult.failed('unknown');
    }
  }

  @override
  Future<Map<String, String>> supportedLanguages() async {
    try {
      final data = await _channel.invokeMethod<Map<Object?, Object?>>(
        'supportedLanguages',
      );
      if (data == null) return const {};
      final result = <String, String>{};
      data.forEach((key, value) {
        if (key is String) result[key] = value as String? ?? key;
      });
      return result;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<void> stop(int session) async {
    try {
      await _channel.invokeMethod<void>('stop', {'session': session});
    } catch (_) {}
  }

  @override
  Future<bool> retry(int session, List<String> languages) async {
    try {
      return await _channel.invokeMethod<bool>('retry', {
            'session': session,
            'languages': languages,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> cancel(int session) async {
    try {
      await _channel.invokeMethod<void>('cancel', {'session': session});
    } catch (_) {}
  }

  @override
  Future<void> done() async {
    try {
      await _channel.invokeMethod<void>('done');
    } catch (_) {}
  }

  @override
  Future<void> playClick(double volume) async {
    try {
      await _channel.invokeMethod<void>('playClick', {'volume': volume});
    } catch (_) {}
  }
}
