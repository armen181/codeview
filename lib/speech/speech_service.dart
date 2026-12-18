import 'dart:async';

import 'package:flutter/services.dart';

/// Events streamed from the native speech recognizer to Dart.
enum SpeechEventType {
  listening,
  partial,
  result,
  error,

  /// The native side restarted the session (offline -> online fallback);
  /// the UI should show the listening state again without any error.
  retrying,
}

class SpeechEvent {
  const SpeechEvent.listening()
    : type = SpeechEventType.listening,
      text = null,
      errorCode = null;

  const SpeechEvent.retrying()
    : type = SpeechEventType.retrying,
      text = null,
      errorCode = null;

  const SpeechEvent.partial(this.text)
    : type = SpeechEventType.partial,
      errorCode = null;

  const SpeechEvent.result(this.text)
    : type = SpeechEventType.result,
      errorCode = null;

  const SpeechEvent.error(this.errorCode)
    : type = SpeechEventType.error,
      text = null;

  final SpeechEventType type;

  /// Recognized text (partial/result) or null.
  final String? text;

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
  /// speech endpoints, no local models). The session streams [events] and
  /// ends with a `result` or `error` event. [languages] selects the
  /// recognition language (first entry wins; empty = system default).
  Future<SpeechStartResult> start({List<String> languages = const []});

  /// Stops listening; the final result arrives via [events].
  Future<void> stop();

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
    switch (call.method) {
      case 'onListening':
        _events.add(const SpeechEvent.listening());
        break;
      case 'onRetrying':
        _events.add(const SpeechEvent.retrying());
        break;
      case 'onPartial':
        _events.add(SpeechEvent.partial(call.arguments as String?));
        break;
      case 'onResult':
        _events.add(SpeechEvent.result(call.arguments as String? ?? ''));
        break;
      case 'onError':
        _events.add(SpeechEvent.error(call.arguments as String? ?? 'unknown'));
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
  Future<SpeechStartResult> start({List<String> languages = const []}) async {
    try {
      final data = await _channel.invokeMethod<Map<Object?, Object?>>('start', {
        'languages': languages,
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
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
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
