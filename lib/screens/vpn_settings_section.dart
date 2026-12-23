import 'package:flutter/material.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/vpn/vpn_profile.dart';

/// Settings > VPN: the profile (import, name, login, remove), the state,
/// and the VPN's switch.
class VpnSettingsSection extends StatefulWidget {
  const VpnSettingsSection({
    super.key,
    required this.vpn,
    required this.store,
    this.onSwitch,
  });

  final VpnController vpn;
  final SettingsStore store;

  /// The home screen's VPN switch — the same one as in the drawer: it saves
  /// the setting, holds or removes the pages, and dials with the stored
  /// profile and login (timeout, retries). Every connect and disconnect
  /// here goes through it: a tunnel started past it left the pages in their
  /// "without the VPN" state. Null only without a home screen (tests).
  final ValueChanged<bool>? onSwitch;

  @override
  State<VpnSettingsSection> createState() => _VpnSettingsSectionState();
}

class _VpnSettingsSectionState extends State<VpnSettingsSection> {
  /// The profile's display name — also the title of the VPN's own
  /// notification (passed to the engine on connect).
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _usernameFocus = FocusNode();
  bool _passwordVisible = false;
  bool _loaded = false;
  String _profileName = '';
  VpnProfile _profile = VpnProfile.parse('');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _password.dispose();
    _usernameFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await widget.store.loadVpnConfig();
    final username = await widget.store.loadVpnUsername();
    final password = await widget.store.loadVpnPassword();
    final name = await widget.store.loadVpnName();
    if (!mounted) return;
    setState(() {
      _profile = VpnProfile.parse(config);
      _username.text = username;
      _password.text = password;
      _name.text = _profileName = name;
      _hasProfile = config.isNotEmpty;
      _loaded = true;
    });
  }

  /// Not [VpnProfile.isValid]: a profile stored by an earlier version stays
  /// usable, whatever it looks like.
  bool _hasProfile = false;

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _switch(bool on) {
    final onSwitch = widget.onSwitch;
    if (onSwitch != null) {
      onSwitch(on);
    } else if (!on) {
      widget.vpn.disconnect();
    }
  }

  void _connect() {
    if (_loginMissing) {
      _askForLogin();
      return;
    }
    _switch(true);
  }

  bool get _loginMissing =>
      _profile.needsLogin && (_username.text.isEmpty || _password.text.isEmpty);

  void _askForLogin() {
    _say('This VPN needs a user name and password');
    _usernameFocus.requestFocus();
  }

  Future<void> _import() async {
    final pick = await pickVpnProfile();
    if (!mounted) return;
    if (!pick.ok) {
      if (pick.unreadable) _say('The file could not be read');
      return;
    }
    final profile = VpnProfile.parse(pick.config);
    if (!profile.isValid) {
      _say('That is not an OpenVPN profile (it names no server)');
      return;
    }
    final name = vpnProfileName(pick.name);
    await widget.store.setVpnConfig(pick.config);
    await widget.store.setVpnName(name);
    // Another server must not get this one's password. A new file for the
    // same server (renewed certificate, other port) keeps it.
    if (_hasProfile && profile.host != _profile.host) {
      await widget.store.setVpnUsername('');
      await widget.store.setVpnPassword('');
      _username.clear();
      _password.clear();
    }
    if (!mounted) return;
    setState(() {
      _profile = profile;
      _hasProfile = true;
      _name.text = _profileName = name;
    });
    if (_loginMissing) {
      _askForLogin();
      return;
    }
    _say('Profile “$name” imported');
    _switch(true);
  }

  Future<void> _removeProfile() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove the VPN profile?'),
        content: const Text(
          'The profile and its login are deleted from this phone. To use the '
          'VPN again you need the .ovpn file.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    _switch(false);
    await widget.store.setVpnConfig('');
    await widget.store.setVpnName('');
    await widget.store.setVpnUsername('');
    await widget.store.setVpnPassword('');
    if (!mounted) return;
    setState(() {
      _profile = VpnProfile.parse('');
      _hasProfile = false;
      _profileName = '';
      _name.clear();
      _username.clear();
      _password.clear();
    });
    _say('VPN profile removed');
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox(height: 72);
    return ListenableBuilder(
      listenable: widget.vpn,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _status(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [if (_hasProfile) _toggle(), _importButton()],
            ),
          ),
          if (_hasProfile) ..._fields(),
        ],
      ),
    );
  }

  Widget _status(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!_hasProfile) {
      return ListTile(
        key: const Key('vpn-settings-row'),
        leading: Icon(Icons.vpn_lock, color: scheme.outline),
        title: const Text('No VPN yet'),
        subtitle: const Text(
          'Import the .ovpn file of your VPN to reach your PCs from anywhere. '
          'codeview then connects by itself when it opens.',
        ),
      );
    }
    final vpn = widget.vpn;
    final (label, color) = switch (vpn.state) {
      VpnConnectionState.connected => ('Connected', Colors.green),
      VpnConnectionState.connecting when vpn.waitingForPermission => (
        'Waiting for your OK…',
        Colors.amber,
      ),
      VpnConnectionState.connecting when vpn.reconnecting => (
        'Reconnecting…',
        Colors.amber,
      ),
      VpnConnectionState.connecting => ('Connecting…', Colors.amber),
      VpnConnectionState.disconnecting => ('Disconnecting…', Colors.amber),
      VpnConnectionState.error => (vpn.error ?? 'Error', scheme.error),
      VpnConnectionState.disconnected => ('Disconnected', scheme.outline),
    };
    return ListTile(
      key: const Key('vpn-settings-row'),
      leading: Icon(Icons.vpn_lock, color: color),
      title: Text(_profileName.isEmpty ? 'VPN' : 'VPN — $_profileName'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          if (_profile.isValid)
            Text(_profile.server, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  Widget _toggle() {
    final (label, icon, on) = switch (widget.vpn.state) {
      VpnConnectionState.connected => (
        'Disconnect',
        Icons.power_settings_new,
        false,
      ),
      // A connect that hangs can be stopped here too.
      VpnConnectionState.connecting => ('Stop', Icons.stop, false),
      VpnConnectionState.disconnecting => ('Connect', Icons.power, null),
      VpnConnectionState.error ||
      VpnConnectionState.disconnected => ('Connect', Icons.power, true),
    };
    return FilledButton.tonalIcon(
      key: const Key('vpn-toggle'),
      onPressed: switch (on) {
        null => null,
        true => _connect,
        false => () => _switch(false),
      },
      icon: Icon(icon),
      label: Text(label),
    );
  }

  Widget _importButton() => _hasProfile
      ? OutlinedButton.icon(
          key: const Key('vpn-import'),
          onPressed: _import,
          icon: const Icon(Icons.file_open_outlined),
          label: const Text('Import another'),
        )
      : FilledButton.icon(
          key: const Key('vpn-import'),
          onPressed: _import,
          icon: const Icon(Icons.file_open_outlined),
          label: const Text('Import .ovpn file'),
        );

  List<Widget> _fields() => [
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: TextField(
        key: const Key('vpn-name-field'),
        controller: _name,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          labelText: 'Name',
          helperText: 'Shown in the VPN notification (from the next connect)',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (v) {
          setState(() => _profileName = v.trim());
          widget.store.setVpnName(v.trim());
        },
      ),
    ),
    // For profiles with `auth-user-pass`: sent with every connect.
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: TextField(
        key: const Key('vpn-username-field'),
        controller: _username,
        focusNode: _usernameFocus,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: 'VPN username',
          helperText: _profile.needsLogin
              ? null
              : 'Not needed for this profile, as far as codeview can see',
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (v) => widget.store.setVpnUsername(v),
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: TextField(
        key: const Key('vpn-password-field'),
        controller: _password,
        obscureText: !_passwordVisible,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: 'VPN password',
          border: const OutlineInputBorder(),
          isDense: true,
          suffixIcon: IconButton(
            icon: Icon(
              _passwordVisible ? Icons.visibility_off : Icons.visibility,
            ),
            tooltip: _passwordVisible ? 'Hide' : 'Show',
            onPressed: () =>
                setState(() => _passwordVisible = !_passwordVisible),
          ),
        ),
        onChanged: (v) => widget.store.setVpnPassword(v),
      ),
    ),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: TextButton.icon(
        key: const Key('vpn-remove-profile'),
        onPressed: _removeProfile,
        icon: const Icon(Icons.delete_outline),
        label: const Text('Remove profile'),
      ),
    ),
  ];
}
