import 'package:flutter/services.dart';

/// What the app needs to know about an .ovpn profile. The engine reads the
/// file itself; this only answers "is it one, for which server, and does it
/// ask for a login?".
class VpnProfile {
  const VpnProfile._({this.host = '', this.port = '', this.needsLogin = false});

  factory VpnProfile.parse(String config) {
    var host = '';
    var port = '';
    var needsLogin = false;
    for (final line in config.split('\n')) {
      final words = line.trim().split(RegExp(r'\s+'));
      switch (words.first) {
        case 'remote' when host.isEmpty && words.length > 1:
          host = words[1];
          if (words.length > 2) port = words[2];
        // Followed by a file name it is still asked for: that file is not
        // on the phone. An inline <auth-user-pass> block is another word.
        case 'auth-user-pass':
          needsLogin = true;
      }
    }
    return VpnProfile._(host: host, port: port, needsLogin: needsLogin);
  }

  /// The first server's address, as written in the file.
  final String host;
  final String port;

  /// The server wants a user name and password that the file does not have.
  final bool needsLogin;

  bool get isValid => host.isNotEmpty;

  /// 'host:port' (or just the host) for display.
  String get server => port.isEmpty ? host : '$host:$port';
}

/// The profile's display name from a picked file's name: some file apps
/// answer with a path or an id in front of it.
String vpnProfileName(String fileName) {
  var name = fileName.split('/').last.trim();
  if (name.toLowerCase().endsWith('.ovpn')) {
    name = name.substring(0, name.length - '.ovpn'.length);
  }
  return name.isEmpty ? 'VPN' : name;
}

/// The answer of the file picker.
class VpnProfilePick {
  const VpnProfilePick({
    required this.ok,
    this.config = '',
    this.name = '',
    this.unreadable = false,
  });

  final bool ok;
  final String config;
  final String name;

  /// A file was picked, but not readable (false with [ok] false: the user
  /// went back without picking one).
  final bool unreadable;
}

/// Reads an .ovpn profile through the native system file picker.
Future<VpnProfilePick> pickVpnProfile() async {
  const channel = MethodChannel('codeview/vpn');
  try {
    final data = await channel.invokeMethod<Map<Object?, Object?>>(
      'pickProfile',
    );
    if (data == null || data['ok'] != true) {
      return VpnProfilePick(ok: false, unreadable: data?['error'] != null);
    }
    return VpnProfilePick(
      ok: true,
      config: data['config'] as String? ?? '',
      name: data['name'] as String? ?? '',
    );
  } catch (_) {
    return const VpnProfilePick(ok: false, unreadable: true);
  }
}
