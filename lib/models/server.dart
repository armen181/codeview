/// The backend a server points at — drives which auth fields the form
/// shows and how the webview authenticates.
enum ServerType {
  /// Kimi Code (`kimi server run`): auth is a single API token, entered in
  /// the web UI's login form.
  kimi,

  /// OpenCode (`opencode web`): HTTP Basic auth — the username is always
  /// `opencode`, only the password is stored.
  opencode,

  /// VS Code web UI: password-only auth like opencode — the username is
  /// always `vscode`, only the password is stored.
  vscode,

  /// A plain web page (temporary tab / bookmark / external link): no
  /// automatic auth — any Basic challenge shows the manual login dialog.
  web,
}

/// A remote kimi/opencode web UI endpoint shown in its own webview.
class Server {
  const Server({
    required this.id,
    required this.name,
    required this.url,
    this.type = ServerType.opencode,
    this.token,
    this.password,
    this.zoomPortrait = 100,
    this.zoomLandscape = 100,
    this.pcMode = false,
    this.temporary = false,
  });

  factory Server.create({
    required String name,
    required String url,
    ServerType type = ServerType.opencode,
    String? token,
    String? password,
  }) => Server(
    id: DateTime.now().microsecondsSinceEpoch.toString(),
    name: name.trim(),
    url: url.trim(),
    type: type,
    token: _normalize(token),
    password: _normalize(password),
  );

  factory Server.fromJson(Map<String, dynamic> json) => Server(
    id: json['id'] as String,
    name: json['name'] as String,
    url: json['url'] as String,
    // Old entries (pre-type) default to opencode; their 'password' maps
    // straight across, 'username' is dropped (opencode's username is
    // always 'opencode').
    type: ServerType.values.asNameMap()[json['type']] ?? ServerType.opencode,
    token: json['token'] as String?,
    password: json['password'] as String?,
    // Legacy single 'zoomPercent' applies to BOTH orientations until the
    // user changes one of them.
    zoomPortrait:
        (json['zoomPortrait'] as num?)?.clamp(50, 200).toInt() ??
        (json['zoomPercent'] as num?)?.clamp(50, 200).toInt() ??
        100,
    zoomLandscape:
        (json['zoomLandscape'] as num?)?.clamp(50, 200).toInt() ??
        (json['zoomPercent'] as num?)?.clamp(50, 200).toInt() ??
        100,
    pcMode: json['pcMode'] as bool? ?? false,
    temporary: json['temporary'] as bool? ?? false,
  );

  final String id;
  final String name;
  final String url;
  final ServerType type;

  /// Kimi API token (type == kimi). Null (or empty) means "ask at login".
  final String? token;

  /// Server password (type == opencode or type == vscode). For opencode
  /// the username is fixed ('opencode', HTTP Basic); for VS Code the
  /// password signs into code-server's login form (cookie session, no
  /// username). Null (or empty) means "ask at login".
  final String? password;

  /// Text-size percentage in PORTRAIT orientation (50-200), applied as
  /// the WebView's textZoom. Defaults to 100.
  final int zoomPortrait;

  /// Text-size percentage in LANDSCAPE orientation (50-200), applied as
  /// the WebView's textZoom. Defaults to 100.
  final int zoomLandscape;

  /// Per-server PC mode: requests the desktop version of the site (desktop
  /// user-agent + wide viewport). Defaults to false.
  final bool pcMode;

  /// A temporary browsing tab (opened by URL, bookmark or an external
  /// link) — persists until the user closes it, but never shows the
  /// edit/delete affordances of configured servers.
  final bool temporary;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'type': type.name,
    'zoomPortrait': zoomPortrait,
    'zoomLandscape': zoomLandscape,
    'pcMode': pcMode,
    'temporary': temporary,
    if (token != null) 'token': token,
    if (password != null) 'password': password,
  };

  Server copyWith({
    String? name,
    String? url,
    int? zoomPortrait,
    int? zoomLandscape,
    bool? pcMode,
    String? token,
    String? password,
  }) => Server(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    type: type,
    token: token ?? this.token,
    password: password ?? this.password,
    zoomPortrait: zoomPortrait ?? this.zoomPortrait,
    zoomLandscape: zoomLandscape ?? this.zoomLandscape,
    pcMode: pcMode ?? this.pcMode,
    temporary: temporary,
  );

  static String? _normalize(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  bool operator ==(Object other) =>
      other is Server &&
      other.id == id &&
      other.name == name &&
      other.url == url &&
      other.type == type &&
      other.token == token &&
      other.password == password &&
      other.zoomPortrait == zoomPortrait &&
      other.zoomLandscape == zoomLandscape &&
      other.pcMode == pcMode &&
      other.temporary == temporary;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    url,
    type,
    token,
    password,
    zoomPortrait,
    zoomLandscape,
    pcMode,
    temporary,
  );
}
