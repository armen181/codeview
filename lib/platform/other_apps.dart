import 'package:flutter/services.dart';

const _channel = MethodChannel('codeview/links');

/// The links another app opens, with what is asked before (`null`: codeview
/// opens no such link). Only these: an app's own link (`intent:`, …) in a
/// page could start anything.
String? otherAppQuestion(Uri link) {
  final to = _address(link);
  return switch (link.scheme) {
    'mailto' => to.isEmpty ? 'Write an e-mail?' : 'Write to $to?',
    'tel' => 'Call $to?',
    'sms' => 'Send a message to $to?',
    _ => null,
  };
}

String _address(Uri link) {
  try {
    return Uri.decodeComponent(link.path);
  } catch (_) {
    return link.path; // written wrongly by the page
  }
}

/// Hands [link] to the phone's app for it; false when there is none.
Future<bool> openInOtherApp(Uri link) async {
  try {
    return await _channel.invokeMethod<bool>('open', '$link') ?? false;
  } catch (_) {
    return false;
  }
}
