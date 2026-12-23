import 'package:flutter/foundation.dart';

/// One recognized text and when it was spoken.
class RecentDictation {
  const RecentDictation(this.text, this.at);

  final String text;
  final DateTime at;
}

/// The last recognized texts, newest first, so that none is lost when it
/// could not be inserted. In memory only: dictated text is never written to
/// disk or to a log.
class RecentDictations extends ChangeNotifier {
  RecentDictations({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const int limit = 10;

  final DateTime Function() _now;
  final List<RecentDictation> _entries = [];

  List<RecentDictation> get entries => List.unmodifiable(_entries);

  void add(String text) {
    if (text.trim().isEmpty) return;
    _entries.insert(0, RecentDictation(text, _now()));
    if (_entries.length > limit) _entries.removeLast();
    notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }
}

/// A recognized text that did not reach the chat input, and why: the user
/// decides (insert it as it is, copy it).
class DictationOffer {
  const DictationOffer({
    required this.text,
    required this.message,
    this.onRetry,
  });

  /// Empty when nothing is known of what was said ([onRetry] is set then).
  final String text;
  final String message;

  /// The recording did not get through: sends it once more.
  final void Function()? onRetry;
}
