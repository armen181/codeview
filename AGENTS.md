# AGENTS.md — codeview

Android-only Flutter app: full-screen webview (flutter_inappwebview) of
opencode, DeepSeek Harness (DSH) and VS Code web UIs, one webview per server, swipe-in drawer to manage
servers. No content modification by design — webviews render pages as served.

## Environment

- Flutter is NOT on PATH: `export PATH="$HOME/Documents/flutter/bin:$PATH"`
  (3.44.x stable). Or use the absolute path.
- Android only (`--platforms=android`), minSdk 24, cleartext HTTP enabled
  (servers are plain http on LAN), package id `com.codeview.codeview`.
- The repo exists on `main`. Commits use the local identity
  `-c user.name=armen -c user.email=armen@local`. Do not push or mutate
  history without explicit user confirmation.

## Commands

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
flutter pub get
flutter analyze
dart format --output=none --set-exit-if-changed .
flutter test
flutter build apk --debug
# Android's own unit tests (Kotlin; after a build). CI does not run them.
(cd android && JAVA_HOME=/opt/android-studio/jbr ./gradlew :app:testDebugUnitTest)
```

## Rules

- Deps allowed: flutter_inappwebview, shared_preferences (runtime); dev-only: integration_test, shelf. Nothing else.
- HTTPS trust is two-layer. (1) App layer, `lib/utils/tls_trust.dart`:
  an untrusted certificate (self-signed, expired, unknown CA) is accepted
  ONLY for private-network hosts (RFC 1918, loopback, link-local,
  100.64/10, `.local`/`.lan`/… and single-label names) or the exact host
  of a configured server — in the webview's
  `onReceivedServerTrustAuthRequest`, the LLM client and the code-server
  login. Public hosts (cloud AI providers — the API key travels there —
  and every temporary tab) keep full validation; never widen this to
  accept-all. (2) Platform layer, `network_security_config.xml`: trusts
  user-installed certs (`src="user"`) and the embedded LAN CA
  (`res/raw/codex_lan_ca.crt`). Mandatory for code-server extension
  panels (Codex chat, …): they REQUIRE a Service Worker, and worker
  fetches bypass `onReceivedSslError`, so only platform-level trust loads
  them.
- Webviews must never inject JS, rewrite URLs, or reformat content.
- HTTP Basic auto-login (opencode, VS Code): `BasicAuthGuard`
  (`lib/utils/basic_auth_guard.dart`) decides — NEVER the plugin's
  `previousFailureCount` (on Android one static counter for all webviews,
  reset only by a page load: a long opencode session's re-challenges added
  up and the third opened the password dialog with a right password). The
  stored password is submitted on every challenge; a burst (>2 within
  10 s) checks it once against the server directly (`checkBasicAuth`):
  401 → the dialog. Only ever sent to the configured server's host.
- Webview renderer death is handled (`useOnRenderProcessGone` +
  `onRenderProcessGone`, server pages and the terminal): unhandled,
  Android kills the WHOLE app when it stops a renderer. The view is
  rebuilt.
- Sessions: live in the app-wide cookie jar (flutter_inappwebview 6.1.5 has no
  per-server data stores). Known limitation: two cookie-auth servers on the
  same host share cookies; revisit when inappwebview 7.x ships.
- PTT (push-to-talk voice input) is ONLINE ONLY and device-independent:
  `FlacRecorder.kt` records 16 kHz PCM and FLAC-encodes it (`FlacEncoder`),
  `GoogleSpeechApi.kt` POSTs it to Google's free speech endpoint
  (`speech-api/v2/recognize`, the public Chromium key), over https only:
  it is what the user said. No
  `SpeechRecognizer`, no local models, no device recognition service —
  works on any Android device with internet. The full-duplex streaming
  variant was ruled out: it needs HTTP/2 and the platform's
  HttpURLConnection negotiates HTTP/1.1 (downstream stalls).
- One dictation at a time (`SpeechHost.kt`, `SpeechSession.kt`): every event
  carries its session id, a session ends with ONE final event, and a cancel
  sends nothing. The watchdog is a failsafe for a STUCK session, not a
  length cap: 25 s, pushed forward by a heartbeat (~1 s) while audio is
  recorded; 60 s after the release. The live preview uploads the clip again
  and again, so it is asked for only when the preview is shown.
- Dictated text stays in memory (`RecentDictations`): never on disk, never
  in a log.
- The PTT button tracks the pointer by id (Listener), so finger drift never
  aborts a hold. Sliding up locks it (hands-free); that ends when the dock
  hides, in the background, or after 2 minutes, and the text is then only
  offered.
- URL, type and password edits RECREATE the server's webview (home_screen
  `_pageKey`, `_newPages`): inappwebview 6.1.5 silently drops loadUrl on live views;
  recreation routes through the reliable first-load path. Cookies
  (sessions) survive in the shared jar.
- Widget tests fake the webview via `HomeScreen.webViewBuilder`.
- `test/flutter_test_config.dart` runs around every test file and refuses
  connections to other computers: a probe a test forgot to fake fails at
  once. Keep it; pass `serverProbe` when the answer matters.
- The dots in the server list ask only while the menu is open, and not
  while the VPN connects (nothing answers then, which says nothing) or in
  the background (the radio would stay awake).
- A page keeps its server's text size (`ServerWebView.zoom`) also while it
  is not shown, and asks for a login only once it is shown: one dialog for a
  burst of requests. Only what the server's OWN host asked for is saved.
- `test/screens/home_pages_test.dart` runs the home screen with its real
  pages on fake webviews (`test/support/fake_web_pages.dart`).
- The address check of the server form (`lib/utils/server_check.dart`)
  sends the typed password only to a server that answers with a Basic login.
- AI settings belong to ONE provider (`SettingsStore.rememberAiSetup`,
  `loadAiSetup`): a key is never sent to another provider.
- The server list (home_screen): every change goes through `_setServers`,
  which keeps the SHOWN server by id and forgets what belonged to removed
  pages. Never set `_servers`/`_activeIndex` apart from it. Everything that
  follows the shown page is in `_activeChanged`.
- Pages are created one by one (`_live`, `_schedulePreload`): the shown one,
  then the two a swipe leads to; the others and saved tabs when opened.
  Taking pages away (VPN) resets this, so they come back the same way.
- The left menu (`_buildDrawer`): servers at the bottom, near the thumb, the
  first one lowest (`reverse: true`), rows of 72 dp or more; browser pages
  (temporary tabs) apart at the top, in what the servers leave free.
  `_moveServer` counts the servers only: browser pages keep their places.
- A server is shown by the logo of its web UI (`ServerIcon`): the makers' own
  favicons, drawn as paths in their own colors. Use it, not a Material icon,
  wherever a server's kind is shown.
- Switching pages (`lib/widgets/server_switch_controller.dart`): the next
  page is a PICTURE that slides over the live one and fades out over the
  real page. Pictures are taken only while nothing moves and no finger is
  down (`takeScreenshot` draws the whole page on the UI thread; doing it at
  the start of a swipe is what made it stutter). A new gesture during the
  settling finishes the pending switch at once, it is never ignored.
- Links that are not web addresses: `linkActionFor`/`newWindowActionFor`
  (server_webview.dart) → `otherAppQuestion` (lib/platform/other_apps.dart).
  Only `mailto`, `tel` and `sms`, and only after the user's tap: a page must
  never start another app, and `intent:` links could start anything.
- Launcher shortcuts (`ServerShortcuts.kt`, lib/platform/): they carry a
  server's id only. The start waits at most 300 ms for "opened with".
- Messages: `_showSnack` only. The home screen has two nested Scaffolds, so
  messages show above the open menu.
- AI Editing Assistant (Settings > AI Editing): when enabled and the
  OpenCode composer already contains text, dictated speech is treated as
  an EDITING INSTRUCTION — the existing text + instruction go to an LLM
  and the structured JSON result (incl. `change_type` + `summary`) is
  applied per the apply mode. Wire formats: OpenAI chat-completions (all
  providers incl. Gemini via its OpenAI-compat endpoint) + Anthropic
  native `/v1/messages`. HTTP is plain `dart:io HttpClient` — no new
  dependencies. "Existing text" is read with `read_script.dart` (read-only).
  Smart apply (`lib/ai/edit_risk.dart`, Settings "When AI changes your
  text": Ask · Smart (default) · Always): Smart applies silently ONLY
  light edits — append/modify/insert, change_type spelling/grammar/
  punctuation/capitalization/formatting/append, confidence >= 0.8, removed
  words <= max(2, 15%), and no changed path/number/URL/code/@mention or
  negation (the local word diff vetoes the model). Everything else shows
  the confirm card. Clarify questions are NEVER auto-answered (any mode).
  Every applied edit offers Undo (exact previous text, no AI call). UI =
  `AiBubble` (lib/widgets/) driven by `AiBubbleController` (lib/ai/): one
  animated surface left of the PTT dock (thinking pill with cancel →
  card / question → toast); the dock's AI icon animates while thinking.
  The flow runs DETACHED from the PTT session, so while a card is open
  ANY dictation answers/refines it (`routeDictation`); edits only land on
  the server the flow started on (bubble dismissed on switch). The old
  `AiEditPopup` sheet remains only for "Edit manually". The API key is stored in SharedPreferences in plaintext, like
  the VPN credentials — never log it. `VoiceEditFlow` (lib/ai/) is the
  injectable decision loop; the app-side wiring lives in
  `HomeScreen._processVoiceResult`.
- Thinking mode (Settings > AI Editing, default ON): wired to the
  provider's own knob — `thinking: {type: …}` for the DeepSeek provider
  (it thinks when nothing is sent),
  `chat_template_kwargs.enable_thinking` (vLLM-style) for Custom
  Endpoint; hidden for other providers. On the OFFICIAL DeepSeek API
  thinking is fast (~1s) and REQUIRED for open-ended edits ("improve
  this", "fix the grammar") to actually produce changes — with it off
  the model may return the text unchanged. NOTE: the opencode.ai zen
  gateway ignores these knobs (verified: response latency 6–42s, not
  controllable via params). The LLM request timeout is 90s because
  gateway thinking responses can exceed 40s.
- Multi-turn editing: `HomeScreen` remembers the last instruction with its
  server and the text it left (`_lastAiEdit`) and passes it as
  `previousInstruction` only while that text still stands there, so "not
  all, only the last one" works and never leaks into another message.
- A dictation belongs to the server it was started on (`_voiceServerId`),
  also when another page is shown by the time the text arrives: plain text
  is inserted there (with a message), an AI instruction is offered.
- No dictation is lost: every path that cannot insert calls
  `SpeechController.offer` (message, text, "Insert as text", Copy). A clip
  that does not get through is sent again after 1, 2, 4 and 8 s; then
  `SpeechHost` keeps it in memory until the next dictation ("Try again").
  A microphone that breaks off ends the recording like a release
  (`AudioPump.kt`). An insert script is good for 4 s: a page that hung must
  not insert a text the user was offered meanwhile.
- VPN: openvpn engine via `axevpn_flutter` (OpenVPN 2.7). CRITICAL: the
  app's gradle sets `jniLibs.useLegacyPackaging = true` — the engine EXECs
  `libovpnexec.so` from disk, and Flutter's default extractNativeLibs=false
  leaves it compressed in the APK (connect fails instantly with ENOENT).
  `abiFilters` = arm64-v8a + armeabi-v7a.
- VPN sessions (`lib/vpn/vpn_controller.dart`): the engine reports the END
  of a session late, after the next one was asked for, and with no name on
  it. So: (1) after `connect`, "disconnected"/"noprocess" is the previous
  session's until the new one showed a stage of its own — taken for a drop
  it made the app dial again and cut the running attempt; (2) a connect over
  a live session stops it first and waits `redialGap` (the old thread, when
  it ends, stops whatever session the engine has by then); (3) the plugin
  has no stage for a refused login (`auth_failed`) and says nothing about a
  refused VPN permission (MainActivity reports it): both are `VpnFailure`s,
  never dialed again by themselves. Other failures are retried for ever
  (1, 2, 5, 15, 30, then every 60 s) and at once when the app comes back.
  A tunnel that is up when the app opens is kept.
- Short breaks (`VpnController.tunnelUp`/`reconnecting`): the VPN runs over
  TCP, so a phone call (4G to 3G) or a change of cell breaks its connection;
  the engine reports `reconnect` and is back in 3-4 s. `sanitizeVpnConfig`
  adds `persist-tun`, so the tunnel stays open meanwhile, what is sent waits
  in it, and the pages STAY (pill "VPN reconnects…"). That is never assumed:
  the tunnel's interface is read at the break and after it (`tunnelInterface`);
  gone or another address → the pages are held and come fresh, as after any
  drop. `persist-tun` also makes the engine keep the server's address it once
  looked up, so after 2 min without an answer codeview dials anew (not while
  the phone has no network, which Android is asked for: a call can suspend
  mobile data; and only in the foreground, else once codeview is back); a
  tap on the pill does it at once. The engine opens a SECOND interface with the same address
  after the break (tun0, tun1): only the address counts. It does so on Wi-Fi
  (it compares its settings without the local networks it added itself, so
  they always differ) and when the network changed. The connections of the
  old one end then (`ERR_CONNECTION_ABORTED`), and one made in that moment
  goes out beside the VPN and hangs ~20 s: 1 s after the break
  `ServerWebViewState.vpnMended` asks once more for a page that failed or
  was loading. A page that is there stays. The plugin passes on
  a stage only when it differs from the last one, so two "unknown" ones in a
  row (`reconnect`, `no_connection`, `noprocess`) reach the app as one.
  `tool/vpn_test/run.sh <device_id>` tests all this on a phone with a
  throwaway VPN server.
- Every connect/disconnect in the UI goes through home_screen
  `_onVpnEnabledChanged` (the drawer switch, Settings > VPN, the
  notification). The notification's Disconnect also works in the background,
  where Flutter draws nothing: never wait there for a frame without forcing
  one, and take pages away with `_newPages`, not by not drawing them.
- Android 13+ shows no notification without a yes: `askForNotifications`
  puts the question once, at the first VPN connect or terminal.
- Pages and the tunnel (home_screen `_vpnPauseServerLoading`,
  `_directOnly`; `lib/vpn/stuck_pages.dart`): a page live WITHOUT the
  tunnel sends its requests over the phone's other network, where a PC
  behind the VPN never answers; those SYN_SENT attempts live ~130 s
  (tcp_syn_retries 6 + 4 linear), fill the webview's 6 connections per
  server and the webview does NOT see the VPN coming back as a network
  change — every later request to that PC (a brand-new page too) hangs
  ~2 min, then "connection timed out"; only a new process drops them
  (proven with /proc/net/tcp on device). So: (1) pages are held (VPN
  waiting view) whenever the VPN is on but its tunnel is not up and
  settled — launch, switch-on, reconnect after a drop (not a short break,
  see above) — and always come
  fresh after a connect (no reload of live pages); (2) switching the VPN
  off removes the pages FIRST, disconnects ~300 ms later, and checks the
  PCs directly (dart:io, 3 s) only once the tunnel is gone; (3) without
  the tunnel (off, failed, idle) only pages whose PC answers directly are
  created, the others get a notice (Turn VPN on / Try again, rechecked
  every 10 s); (4) fallback for an unexpected drop: 8 s after the
  connect, a page with no answer from a PC that answers directly →
  codeview restarts itself (`RestartActivity`, own process; foreground
  only, at most once per 10 min). A failed connect never holds the pages.
- GoProxy (`lib/goproxy/`, Settings > GoProxy, drawer row, GoProxy
  screen): native client of the user's GoProxy (go-proxy repo,
  `docs/API.md`). Admin API on :4881, proxy on :4880 (`parseGoProxyAddress`
  derives both from a bare host). Connect = ONE web login
  (`POST /api/auth/login {username,password}` → `{session}`) that mints
  codeview's own device token (`POST /api/tokens`, `gpx_…`). Stored: the
  addresses, admin user name, that token, and — only when the user ticks
  "Remember on this phone" (default on, in the connect form and the
  password prompt) — the admin password ENCRYPTED with an Android Keystore
  AES-GCM key (`SecretBox.kt` / `lib/data/secret_box.dart`,
  `goproxy_password_vault.dart`; never plain text, unreadable after a
  restore elsewhere). `withWeb` uses it before asking; one GoProxy
  rejects is forgotten AT ONCE and the user asked (wrong passwords count
  toward GoProxy's login lockout: never retry it). Forget: Settings →
  GoProxy; Disconnect forgets it too. Device token: state, stats, providers, failed, sessions,
  machines (read), routing pause, clear errors, session pause/resume, API
  users. Web login ONLY (403 "web login required" for a device token):
  Remote-PC writes, `webui/password`, MCP, opencode sign-ins, the
  terminal, raw provider keys (`/api/state?showKeys=1`) and the config with
  keys (plus GoProxy's 10-minute password re-check; for the last two the
  client sends `POST /api/auth/verify-password` first) — codeview uses
  the remembered admin password, else asks.
  GoProxy decides, codeview shows: the next account and why (`routing.next`,
  `/api/routing/preview`), models joined over the providers
  (`/api/models`, `goproxy_catalog.dart`), usage windows
  (`accounts[].windows`), a request's speed (`speedTps`; missing = not
  measured, never computed here), open requests (`/api/requests/active`).
  Do not rebuild these rules in Dart: they differed before. GoProxy 1.0.0
  has none of them: `gpOlder` turns its 404 into "Update GoProxy", and
  `GpAccount`/`activeAccount` fall back to `quota` and the last used
  account. A routing exception is saved under the bare model name and
  always with `useOthers`; the rule `*` goes last. Import
  (`goproxy_import.dart`): the user chooses first
  (`ui/pc_import_sheet.dart`; `pcImportItems` = what a PC has, why not, and
  what codeview has already; a new terminal starts without a tick), and an
  item without a tick is left alone, never deleted. By its address only a
  server added by hand is matched (`_addedByHand`), never one of another PC:
  PCs swap addresses. "Open" and "Open DSH"
  import only that one; the admin password is asked after the choice, and
  only when an item `needsWeb`. PCs whose opencode web UI is openable
  (confirmed, checked, online, `webUIHost` 0.0.0.0, `webUIOn`) become
  OpenCode servers `http://host:<webUIPort|49374>` with the web UI
  password (Basic auth user `opencode`); stable id `goproxy-<pcId>`, an
  server added by hand at that address is updated, never duplicated; a PC
  whose DSH web UI runs also becomes a DSH server (see DSH servers), and
  its terminal one of type `terminal` (see Terminal servers). An
  action that restarts opencode or DSH on a PC goes through `_startJob`,
  which reads the PC's `work` first and asks: do it now, or `whenIdle` (the
  setups and `dsh-disconnect` cannot wait). `waitingJob` has its own card.
  The PC page's DSH section runs GoProxy's
  `dsh-setup|dsh-update|dsh-restart|dsh-rollback|dsh-linger|dsh-disconnect`
  jobs; Set up
  DSH (and Setup OpenCode) give AI access to Remote PCs — "All PCs, also
  ones added later" (`mcpAllMachines`, detected from
  `/api/openapi.json`; an older GoProxy gets every current PC id) —
  turning GoProxy's MCP server on when it is off. An unchanged choice (or
  no PC list to choose from) sends no MCP fields and leaves MCP as it is;
  "All PCs" is the default only for a DSH not connected yet, so "Set up
  again" never quietly re-grants access. A finished DSH setup or restart
  updates what codeview has of that PC and adds nothing (`onRefreshPc`). AI
  editing via GoProxy: API user `codeview` (token regenerated if it
  exists), provider `goproxy`, endpoint = proxy URL. GoProxy writes unset
  times as year 1 — parsers treat that as null. Full web-UI parity lives
  in `lib/goproxy/ui/` (Overview/Stats/Sessions/PCs + More: Accounts &
  users, Routing, Models, Settings incl. an Advanced JSON editor, Request
  log, sign-ins, MCP, log; PC page with jobs; xterm.js terminal served by
  GoProxy at `/vendor/xterm/`, ticket fetched natively — the terminal page
  is codeview's OWN page, not a server page). Web-login steps go through
  `GoProxyController.withWeb` (session in MEMORY only; "password required"
  → remembered password or ask + resend with `password`). An open
  terminal holds `BackgroundKeepAlive` (`lib/platform/keep_alive.dart` →
  `KeepAliveService.kt`, foreground service type specialUse, quiet
  "Terminal open: …" notification) so Android's background cleaner
  (seen: exit reason KILL BACKGROUND) does not close it; GoProxy itself
  still closes the connection of a terminal idle for 30 minutes. GoProxy
  keeps the shell for 24 hours (`keep: true`): `TerminalLink` holds its id,
  goes back to it after a lost connection (6 tries, and again when the app
  comes to the front), and ends one nobody typed in when the page is left. An
  older GoProxy never sends an id; then nothing is kept. Live updates: `GET /api/events` with
  the device token while a page that shows GoProxy is looked at
  (`goproxy_live.dart`: 40 s without a line = lost, tried again after 3 s up
  to 60 s; meanwhile a read every 15 s). Its netguard rejects
  Host names it doesn't know (421): connect by the PC's LAN IP. Tests:
  `test/goproxy/` (fakes subclass `GoProxyClient`; tests using real
  sockets after `TestWidgetsFlutterBinding` must reset
  `HttpOverrides.global = null`).
- GoProxy screens, how they are built: a page that reads by itself uses
  `GpWhileShown` or `GpLivePage` (`ui/goproxy_shown.dart`), never its own
  timer, so nothing runs while it is not looked at. A choice that saves at
  once is a `GpChoice`; fields in long lists sit in a `GpKeepAlive`. "Done"
  is said only after `gpCallDone`/`gpWebDone`. Small coloured text goes
  through `gpChip` or `gpTextColor` (contrast at least 4.5:1). Copy with
  `gpCopy`; huge texts are shown by `GpLongText`. A change built from the
  state reads `_gp.state` at the moment it is sent, one after the other.
- Page profiles (`lib/pages/page_profile.dart`): every chat-page feature
  reads the server type's `PageProfile` — opencode (`kOpencodeProfile`)
  and DSH (`kDshProfile`); VS Code and plain pages have none and get NO
  scripts. A profile says where the composer is, where a touch counts as
  the user's (`touchSelector`), which buttons to hide until it has text,
  which menus/sheets push the PTT dock aside, and whether the composer is
  a rich-text editor that handles input itself (`editorHandlesInput`).
- Composer helper (`lib/opencode/composer_script.dart`, injected at
  document start + after each load, profile pages only): (1) the page may
  NOT focus the composer by itself (opencode does on session open /
  leaving a subagent, DSH when its + is tapped — the phone keyboard pops
  up) — programmatic `focus()` is ignored and other focus is dropped
  unless the user touched the composer (DSH: its composer card, but not
  the card's buttons — +, model, Send never pop the keyboard) in the last
  second or codeview's insert set
  `__codeviewAllowComposerFocus`; (2) the profile's buttons are hidden
  unless the composer holds text (class `codeview-composer-has-text` on
  `<html>`): opencode's touch bar (`+ / @ !`, Send/Stop), DSH's card row
  (+, access mode, model, Send) — DSH's row stays while "Stop
  generating" shows. Only the helper's own style element and that one
  class are added.
- Composer edits (insert/read/replace) target only the profile's
  composer element: opencode `div[data-component="composer-editor"]`
  (older servers `div[data-component="prompt-input"]`); DSH
  `div[data-composer-input]`. DSH's composer is a Lexical editor: it keeps
  its own selection and applies `execCommand` itself, so the insert sends
  a synthetic `selectionchange` first and NO input event (one typed the
  text twice), sends text with line breaks as a paste (insertText drops
  them; 60 lines stay text), clears with a `beforeinput` delete
  (`execCommand('delete')` is ignored), and auto-send presses Enter
  ~150 ms later (right away it sends nothing). Reading joins Lexical's
  blocks and `<br>`s with `\n` (`textContent` glued the lines, and AI
  edits/Undo lost them). When a page redesigns its composer, PTT reports "Could
  not insert the recognized text" — re-check the profile against the
  served bundle (DSH: `dsh-client-ui-conversation`).
- DSH servers (`ServerType.dsh`, `lib/dsh/`): only the address is stored.
  DSH's web UI answers a page without its cookie with a plain 401 (no
  Basic challenge); `ServerWebView` shows "Signing in to DSH…" and
  `DshSignIn` gets the PC's current login link from GoProxy
  (`POST /api/machines/{id}/dsh/login`, web login — remembered admin
  password, else a prompt), loaded once through the recreate path
  (`signInLink`). DSH's cookie (30 days, survives DSH restarts) is bound
  to host:port: when the link's address differs, the server's URL follows
  it first. One automatic try per server per minute, else a notice (Try
  again, paste DSH's own link, Open GoProxy). The page's state is
  `DshPageSignIn` (tested): a 401 while a login link loads is DSH
  refusing it → a notice, never an endless spinner; a page that is not
  the visible one waits until it is shown; `DshSignIn.run` runs one at a
  time (no stacked prompts, no repeated wrong logins); link hand-overs
  (`DshLink`) compare by identity (GoProxy returns the same link until DSH
  restarts). Import gives a hand-added DSH server at the PC's address the
  import id, so it signs in through GoProxy too. The link is NEVER stored or
  logged; a rebuilt view never reloads it. Imported DSH servers have the
  id `goproxy-dsh-<pcId>` and the name `<PC> · DSH`. Address: the PC's own
  `http://<dshListen>/` when GoProxy reaches it there (`dshOpenable`), else
  through GoProxy (`dshThroughGoProxy`: DSH answers only on the PC itself,
  the default for a PC added now): `http://<GoProxy>:<port>/pc/<id>/dsh/`,
  one port per PC. There the link comes from `…/dsh/open` (`gp_ticket`, good
  once, 60 s) and the cookie ends with codeview's web login, so a new one is
  asked for by itself. `fetchDshLink` picks the way; "Open DSH" imports it
  again when the PC changed from one to the other.
- Terminal servers (`ServerType.terminal`, `goproxy/terminal_server.dart`):
  id `goproxy-terminal-<pcId>`, name `<PC> · Terminal`, one per PC. All have
  GoProxy's address, so they are matched by their id ONLY, never by address,
  and `_urlOf` gives the address GoProxy has now. Their page is
  `TerminalPage(inList: true)`, the same as GoProxy > PCs > Terminal:
  - made when it is first shown, never ahead of time (GoProxy allows eight
    shells); a page nobody sees (`_seen`: another server is shown, or
    GoProxy's pages or the settings lie on top) never asks for the password,
    and catches up when it is seen again (`_missed`);
  - it stays connected while another server is shown, and goes back to ITS
    shell after codeview was closed or the VPN dropped (`_shellToOpen`, kept
    in `SettingsStore.setTerminalShell`). Without one it takes a kept shell
    nobody has open, never one somebody is looking at;
  - no dot, no address, no PC mode, no bookmark: GoProxy answering says
    nothing about the PC;
  - the zone of the swipe to another server begins above its keys;
  - dictation is typed WITHOUT Enter, also with "send by itself" on, and line
    breaks become spaces (`terminalText`, `cvInsert`): never let a dictated
    command run by itself. Like an insert script it is good for 4 s, and a
    space goes in front when a word ends at the cursor. No AI editing.
  "Show as server" (`terminal-as-server`) hands the shell over
  (`_handedOver`, `_startShells`): leaving that page must not end it.
  Deleting the entry ends only a shell nobody typed in (`endUnused`). An
  older codeview saves the type as opencode; `Server.fromJson` knows it by
  its id.

## Releases (GitHub)

- `.github/workflows/ci.yml`: pull requests only — analyze, format, tests.
  Builds and uploads nothing.
- `.github/workflows/release.yml`: only for a pushed tag `vX.Y.Z` — checks,
  then ONE release APK (`codeview-vX.Y.Z.apk`, versionName from the tag,
  versionCode = run number) published as that tag's GitHub release.
- Signing: release APKs are signed with the app's key, the debug keystore
  (as local builds). CI restores it from the secret
  `ANDROID_DEBUG_KEYSTORE` (base64) to the path in `CODEVIEW_KEYSTORE`,
  which `android/app/build.gradle.kts` signs with — explicitly, because the
  runner keeps its own debug keystore elsewhere (v1.0.0 got signed with
  it). The workflow refuses to publish an APK whose certificate SHA-256 is
  not `fcdf46b4…6627ae`, so a release always installs over the app.
- Release: `git tag vX.Y.Z && git push origin vX.Y.Z`.

## Integration tests (on-device)

Suite: `integration_test/suite/` — real app pumped on a real device with an
in-process shelf mock server (`MockWebServer` on 127.0.0.1; the webview
loads its pages, the request log proves navigation). Harness: `harness.dart`
(`DeviceHarness.boot` clears device prefs, captures FlutterErrors — assert
`h.errors` empty at test end). Never `pumpAndSettle` on device — use
`h.pumpUntil`.

Run (device id defaults to 20d3e710):

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
tool/run_device_suite.sh [device_id]   # all tests, in a copy next to the app
tool/device_test.sh <device_id> <file> # one test file, in that copy too
REAL_SERVER_PASSWORD=... tool/setup_device.sh [device_id]  # write the real opencode server into prefs + clean reinstall (password never in the repo)
tool/install_clean.sh [device_id]      # just reinstall a launchable debug APK
AI_API_KEY=sk-... tool/setup_ai.sh [device_id]  # write AI editing settings into prefs (defaults: official DeepSeek, deepseek-flash; override with AI_PROVIDER/AI_MODEL/AI_ENDPOINT)
```

> NEVER run `flutter test -d` by hand, also not with
> `CODEVIEW_APP_ID_SUFFIX=.test`. At its end it uninstalls the package of the
> APK that lay in `build/` before its own build; after a normal build that is
> the REAL app with everything saved in it (it happened, Dec 2026).
> `tool/device_test.sh` runs the tests in `com.codeview.codeview.test` next to
> the app, passes `--no-uninstall` and removes only that copy. The harness
> refuses to run anywhere else, because it clears the settings.

The two setup scripts (`setup_device.sh`, `setup_ai.sh`) do write into the real
app, on purpose; they end with `install_clean.sh`.

A release build after device tests: without `--no-pub`, or Android's plugin
list still holds the test plugin and javac fails.

Frame times (`switch_frames_test.dart`, standalone; ten swipes over three
pages, needs a profile build):

```bash
CODEVIEW_APP_ID_SUFFIX=.test flutter drive --profile -d <device> \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/suite/switch_frames_test.dart
```

On the phone (120 Hz, 8.3 ms a frame), Dec 2026: about 1150 frames, 99 % within
3 ms (UI thread) and 5 ms (raster), 3 over 8.3 ms, none over 16.7 ms. The old
two-snapshot transition measured the same (1 over 8.3 ms): what felt bad there
was waiting for its pictures, not the drawing.

`goproxy_live_test.dart` is standalone (not in `all_tests.dart`) and runs only
in that copy: the GoProxy screens against a real GoProxy — a TEST one, never
the one in use, because it changes routing. It needs accounts, a model
GLM-5.3 and a connected PC "Laptop" with DSH and one open request. Pass
`GP_TEST_ADDRESS` and `GP_TEST_PASSWORD` as dart-defines. It prints
`SHOT <name>` when a page is ready for a screenshot.

`setup_real_servers_test.dart` is standalone (not in `all_tests.dart`) —
it writes the real server (OpenCode Real :4096) into
the device prefs without pumping the app (live webviews corrupt runs).
`setup_ai_settings_test.dart` is standalone too (writes AI settings,
called by `tool/setup_ai.sh`).

`auth_auto_login_test.dart` is in the suite: hermetic on-device regression
for HTTP Basic auto-login. The mock's `/authpage` models a session-expiry
re-challenge (401 twice, then accept); the test proves the stored opencode
password auto-submits across both challenges (page renders, no manual
dialog) and that a wrong stored password surfaces the manual dialog (the
direct check gets 401) instead of looping.

`dsh_sign_in_test.dart` is in the suite: the mock's `/dsh/` models DSH's
web UI (401 without its cookie, `?token=` sets the cookie and redirects);
a DSH server not linked to GoProxy must show the sign-in notice, and a
pasted login link must sign in and render the page.

`ptt_long_hold_test.dart` is standalone (not in `all_tests.dart`): holds
the PTT button for 35 real seconds and asserts the session stays listening
(no watchdog timeout). It needs the mic permission of the copy it runs in
(`tool/device_test.sh` removes the copy at the end: allow it while it runs).

`ai_editing_live_test.dart` is the LIVE LLM test: real device + real LLM
endpoint. Defaults to the official DeepSeek API (`deepseek-flash`,
https://api.deepseek.com/v1/chat/completions — fast, ~1s, no thinking);
overridable via AI_TEST_PROVIDER/AI_TEST_ENDPOINT/AI_TEST_MODEL (the
opencode.ai gateway is ~6-42s and ignores the thinking knobs). The API
key is injected with `--dart-define=AI_TEST_API_KEY=...` (never in the
repo); without it the test is skipped. The mock speech channel fakes
dictation, the mock chat page mirrors the composer, and the popup must
appear before Apply replaces the text.
