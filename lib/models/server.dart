/// The backend a server points at — drives which auth fields the form
/// shows and how the webview authenticates.
enum ServerType {
  /// OpenCode (`opencode web`): HTTP Basic auth — the username is always
  /// `opencode`, only the password is stored.
  opencode,

  /// DeepSeek Harness web UI (`dsh --profile web`): a 30-day cookie from
  /// its one-time login link (`/?token=…`). Nothing is stored: codeview
  /// gets a fresh link from GoProxy when DSH asks (`lib/dsh/`).
  dsh,

  /// VS Code web UI: password-only auth like opencode — the username is
  /// always `vscode`, only the password is stored.
  vscode,

  /// A plain web page (temporary tab / bookmark / external link): no
  /// automatic auth — any Basic challenge shows the manual login dialog.
  web,

  /// The terminal of one of GoProxy's Remote PCs: codeview's own page
  /// (`lib/goproxy/ui/terminal_page.dart`), no web UI. Its address is
  /// GoProxy's; nothing secret is stored.
  terminal,
}

/// A remote web UI endpoint (opencode, DSH, VS Code, or a plain page)
/// shown in its own webview.
class Server {
  const Server({
    required this.id,
    required this.name,
    required this.url,
    this.type = ServerType.opencode,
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
    String? password,
  }) => Server(
    id: DateTime.now().microsecondsSinceEpoch.toString(),
    name: name.trim(),
    url: url.trim(),
    type: type,
    password: _normalize(password),
  );

  factory Server.fromJson(Map<String, dynamic> json) => Server(
    id: json['id'] as String,
    name: json['name'] as String,
    url: json['url'] as String,
    type: _typeOf(json['type'], json['id'] as String),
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
    if (password != null) 'password': password,
  };

  Server copyWith({
    String? name,
    String? url,
    int? zoomPortrait,
    int? zoomLandscape,
    bool? pcMode,
    String? password,
  }) => Server(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    type: type,
    password: password ?? this.password,
    zoomPortrait: zoomPortrait ?? this.zoomPortrait,
    zoomLandscape: zoomLandscape ?? this.zoomLandscape,
    pcMode: pcMode ?? this.pcMode,
    temporary: temporary,
  );

  /// The ids of the terminals of GoProxy's PCs begin with it.
  static const terminalIdPrefix = 'goproxy-terminal-';

  /// Old entries (pre-type) default to opencode; their 'password' maps
  /// straight across, 'username' is dropped (opencode's username is
  /// always 'opencode'). Kimi servers (removed) become plain pages so
  /// nothing the user saved vanishes; their token is dropped.
  ///
  /// A codeview without terminals saves one as an opencode: its [id] still
  /// says what it is.
  static ServerType _typeOf(Object? name, String id) {
    if (id.startsWith(terminalIdPrefix)) return ServerType.terminal;
    if (name == 'kimi') return ServerType.web;
    return ServerType.values.asNameMap()[name] ?? ServerType.opencode;
  }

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
    password,
    zoomPortrait,
    zoomLandscape,
    pcMode,
    temporary,
  );
}
