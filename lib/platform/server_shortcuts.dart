import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:codeview/models/server.dart';

/// The servers in the launcher: a long press on codeview's icon lists them,
/// each can be dragged to the home screen (native: ServerShortcuts.kt).
class ServerShortcuts {
  ServerShortcuts([this._channel = const MethodChannel('codeview/shortcuts')]);

  /// What launchers have room for.
  static const int limit = 4;

  final MethodChannel _channel;
  List<Map<String, String>>? _shown;

  /// [onOpen] gets the id of a server chosen there while codeview runs.
  void listen(ValueChanged<String> onOpen) =>
      _channel.setMethodCallHandler((call) async {
        final id = call.arguments;
        if (call.method == 'open' && id is String) onOpen(id);
      });

  void clearHandler() => _channel.setMethodCallHandler(null);

  /// The server codeview was started with there; null: with none. Answers
  /// once, and soon: the start waits for it.
  Future<String?> opened() async {
    try {
      return await _channel
          .invokeMethod<String>('opened')
          .timeout(const Duration(milliseconds: 300));
    } catch (_) {
      return null;
    }
  }

  /// Lists the first of [servers] (tabs are not listed).
  Future<void> show(List<Server> servers) async {
    final entries = [
      for (final s in servers.where((s) => !s.temporary).take(limit))
        {'id': s.id, 'name': s.name},
    ];
    if (listEquals(
      [for (final e in entries) '${e['id']} ${e['name']}'],
      [for (final e in _shown ?? const []) '${e['id']} ${e['name']}'],
    )) {
      return;
    }
    _shown = entries;
    try {
      await _channel.invokeMethod<void>('show', entries);
    } catch (_) {}
  }
}
