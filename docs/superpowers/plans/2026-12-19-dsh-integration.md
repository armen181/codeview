# DSH in codeview (kimi removed) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** DeepSeek Harness (DSH) web UIs become a codeview server type with automatic sign-in, GoProxy PC-page controls, import and MCP setup, and all opencode page features; kimi is removed.

**Architecture:** Part 1 adds `ServerType.dsh` and a testable sign-in unit (`lib/dsh/`) that turns DSH's main-frame 401 into a GoProxy `/dsh/login` link loaded through the webview's recreate path. Part 2 extends the GoProxy models, client, import plan and PC page. Part 3 replaces "is opencode" checks with a per-type `PageProfile` that every page script reads.

**Tech Stack:** Flutter 3.44 (Android only), flutter_inappwebview 6.1.5, shared_preferences; tests with flutter_test.

**Spec:** `docs/superpowers/specs/2026-12-19-dsh-integration-design.md`

## Global Constraints

- No new dependencies (runtime: flutter_inappwebview, shared_preferences; dev: integration_test, shelf).
- `export PATH="$HOME/Documents/flutter/bin:$PATH"`; every task ends green on `flutter analyze`, `dart format --output=none --set-exit-if-changed .`, `flutter test`.
- Commits: `git -c user.name=armen -c user.email=armen@local commit`, on branch `feature/dsh`, message body ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. No push.
- DSH's login token (`?token=`) is never persisted, logged, or shown (debug overlay included).
- Plain web pages and VS Code get no scripts; DSH pages get only what opencode gets.
- GoProxy web-login steps go through `GoProxyController.withWeb` (or `gpWeb` in GoProxy UI); a rejected admin password is never retried.
- Imported DSH server id: `goproxy-dsh-<pcId>`; name `<PC name> · DSH`; URL `http://<dshListen>/`.
- MCP all-PCs support detected by `GET /api/openapi.json` text containing `mcpAllMachines`.
- Device: phone over adb (`~/Android/Sdk/platform-tools/adb`), install with `adb install -r` only; never uninstall; the on-device suite (wipes prefs) only with the owner's OK. No Set up / Restart / Disconnect DSH and no MCP switch on the owner's GoProxy without asking first.

## Review Focus

1. A DSH server added by host name while GoProxy's link uses the IP (cookie is bound to host:port): expect the server URL to follow the link's origin and ONE sign-in, never a loop. (Task 3 test `link on another host moves the server`.)
2. The admin-password prompt cancelled, or GoProxy down, during sign-in: expect a notice with Try again and paste, no repeated prompts. (Task 3 tests `cancelled prompt is a notice`, `GoProxy error is a notice`.)
3. A stale imported DSH server whose PC was removed from GoProxy (404 on `/dsh/login`): expect a notice, no crash. (Task 3 test `unknown PC is a notice`.)
4. An older GoProxy without DSH fields in the PC JSON: expect the DSH section to show "Not installed" and actions to surface GoProxy's error as a snackbar. (Task 5 test `old GoProxy JSON parses as no DSH`.)
5. Renderer death after a sign-in: the rebuilt view must load the current page, not the used token link (manual device check in Task 3; `_rendererGone` already uses `_currentUrl`).

---

## Part 1 — DSH server type, sign-in, kimi removed

### Task 1: Server model — `dsh` replaces `kimi`

**Files:**
- Modify: `lib/models/server.dart`
- Test: `test/models/server_test.dart`, `test/data/server_store_test.dart`

**Interfaces:**
- Produces: `enum ServerType { opencode, dsh, vscode, web }`; `Server` without `token` (field, constructor param, `create`, `copyWith`, `toJson`, `==`, `hashCode`); `Server.fromJson` maps `'kimi'` → `ServerType.web` and ignores `token`.

- [ ] **Step 1: Failing tests** in `server_test.dart`: `kimi entries load as plain web pages` (`fromJson({'id':'1','name':'K','url':'http://x:58627','type':'kimi','token':'t'})` → `type == ServerType.web`, `toJson()` has no `'token'` key); `dsh round-trips` (`Server.create(name:'D', url:'http://192.0.2.5:3080/', type: ServerType.dsh)` → `fromJson(toJson())` equal, `toJson()['type'] == 'dsh'`). Remove/replace existing kimi/token tests in both files.
- [ ] **Step 2:** `flutter test test/models/server_test.dart` → FAIL (`dsh` undefined).
- [ ] **Step 3:** Implement in `server.dart`; doc comments: DSH = DeepSeek Harness web UI, cookie sign-in via its login link, nothing stored.
- [ ] **Step 4:** Tests pass. `flutter analyze` will now fail in callers — fixed in Task 2 (commit both together).

### Task 2: Kimi out of the app; DSH in the form

**Files:**
- Modify: `lib/screens/server_form_sheet.dart`, `lib/screens/home_screen.dart` (form call sites ~1794/1806, icon ~3027, empty text ~2308), `lib/widgets/server_webview.dart` (`basicAuthUsername`, delete `_maybeAutoLoginKimi` and its call), `integration_test/suite/mock_web_server.dart`, `integration_test/suite/setup_real_servers_test.dart`, `tool/setup_device.sh`, `README.md`, `AGENTS.md`, `IMPROVEMENTS.md` (server-type mentions only)
- Create: `lib/dsh/dsh_link.dart`
- Test: `test/screens/server_form_sheet_test.dart`, `test/dsh/dsh_link_test.dart`, `test/screens/home_screen_test.dart` (kimi fixtures → opencode/dsh)

**Interfaces:**
- Produces (`lib/dsh/dsh_link.dart`):
  - `Uri? parseDshLoginLink(String text)` — http/https, host non-empty, exactly one non-empty `token` query value, else null.
  - `String dshServerBase(Uri link)` — `'${scheme}://${host}:${port}/'` (IPv6 bracketed).
  - `bool sameDshOrigin(String serverUrl, Uri link)` — scheme, lowercased host and effective port equal.
- Produces (form): `class ServerFormResult { final Server server; final Uri? signInLink; }`; `Future<ServerFormResult?> showServerFormSheet(BuildContext, {Server? existing})`. Remove `serverTokenFieldKey`.

- [ ] **Step 1: Failing tests.** `dsh_link_test.dart`: parses `http://192.0.2.5:3080/?token=abc` (base `http://192.0.2.5:3080/`); rejects no token, two tokens, empty token, `ftp:`; `sameDshOrigin('http://192.0.2.5:3080/', link)` true and false for port 3081 / other host. Form test `DSH with a pasted login link saves the clean address and returns the link`: choose segment `DSH`, URL field `http://192.0.2.5:3080/?token=abc`, save → result `server.url == 'http://192.0.2.5:3080/'`, `server.type == ServerType.dsh`, `signInLink.toString()` contains `token=abc`, `server.password == null`. Form test `no Kimi choice` (`find.text('Kimi')` none).
- [ ] **Step 2:** Run both → FAIL.
- [ ] **Step 3:** Implement. Form: segments OpenCode · DSH · VS Code; DSH shows only name and URL; URL helper `"DSH's web UI, e.g. http://192.168.1.20:3080/ — or paste DSH's login link to sign in"`; a URL with `token` is split via `parseDshLoginLink`/`dshServerBase`. HomeScreen: form callers use `.server`; a non-null `signInLink` goes to `_signInLinks[server.id]` (Task 3 field; until then store it in a `final _signInLinks = <String, Uri>{}` map unused). Icon for `dsh`: `Icons.smart_toy_outlined`. Empty text: `'Add an opencode, DSH or VS Code web UI to start browsing.'`. Integration: drop kimi pages and `Kimi Real`; `setup_device.sh` and AGENTS.md text say opencode only.
- [ ] **Step 4:** `flutter analyze` clean (no `kimi` server-type references left: `grep -rn "ServerType.kimi\|serverTokenFieldKey\|_maybeAutoLoginKimi" lib test integration_test` → nothing); `flutter test` all green.
- [ ] **Step 5: Commit** Tasks 1+2: `feat(servers): DeepSeek Harness server type; kimi removed`.

### Task 3: DSH sign-in (unit, notice, webview and home wiring) + GoProxy `dshLogin`

**Files:**
- Create: `lib/dsh/dsh_sign_in.dart`, `lib/widgets/dsh_sign_in_view.dart`
- Modify: `lib/goproxy/goproxy_client.dart`, `lib/widgets/server_webview.dart`, `lib/screens/home_screen.dart`
- Test: `test/dsh/dsh_sign_in_test.dart`, `test/widgets/dsh_sign_in_view_test.dart`, `test/goproxy/goproxy_api_test.dart`

**Interfaces:**
- Consumes: Task 2 `parseDshLoginLink`, `dshServerBase`, `sameDshOrigin`.
- Produces:
  - `GoProxyClient.dshLogin(String machineId, {String? password}) → Future<String>`: `POST /api/machines/{id}/dsh/login`, body `{'password': password}` only when non-null, returns `url`.
  - `String? dshMachineIdOf(Server s)` → the id after `goproxy-dsh-` for `ServerType.dsh`, else null. `String importedDshServerId(String machineId) => 'goproxy-dsh-$machineId'` (lives here; Task 5 imports it).
  - `sealed class DshSignInResult`; `DshSignInLoad(Uri link, String serverUrl)` (serverUrl = the URL the server must have, possibly new); `DshNotice(String message, {bool offerGoProxy = false})`.
  - `class DshSignIn { DshSignIn({required bool Function() goProxyReady, required Future<String?> Function(String machineId) fetchLink, DateTime Function()? now}); Future<DshSignInResult> run(Server server, {bool force = false}); }` — `fetchLink` returns null when the password prompt was cancelled and throws `GoProxyException` otherwise.
  - `ServerWebView` new params: `Future<DshNotice?> Function({required bool force})? onSignInRequired` (null result = a link is coming through `signInLink`), `Uri? signInLink`, `VoidCallback? onSignInLinkUsed`, `VoidCallback? onOpenGoProxy`.
  - `DshSignInView({required DshNotice notice, required Server server, required ValueChanged<Uri> onLink, required VoidCallback onRetry, VoidCallback? onOpenGoProxy})`.

`DshSignIn.run` rules (exact messages):
1. `dshMachineIdOf(server) == null` → `DshNotice("Sign in to DSH: paste the login link DSH printed (http://…/?token=…).")`.
2. `!goProxyReady()` → `DshNotice("Connect GoProxy in Settings to sign in to DSH automatically, or paste DSH's login link.", offerGoProxy: true)`.
3. Not `force` and the last automatic attempt for this server id was < 60 s ago → `DshNotice("DSH did not accept the sign-in. Try again, or paste DSH's login link.")`.
4. Record the attempt time; `fetchLink(pcId)`: null → `DshNotice("Sign-in cancelled.")`; `GoProxyException` 409 → `DshNotice("DSH isn't running on that PC. Start it on the PC's page in GoProxy.", offerGoProxy: true)`; 404 → `DshNotice("GoProxy no longer has this PC. Import the Remote PCs again.", offerGoProxy: true)`; other → `DshNotice(e.message)`; unparsable link → `DshNotice("GoProxy sent a login link codeview can't use.")`.
5. Success → `DshSignInLoad(link, sameDshOrigin(server.url, link) ? server.url : dshServerBase(link))`.

- [ ] **Step 1: Failing tests** `dsh_sign_in_test.dart` (fake `fetchLink`, fake clock): `manual server is asked to paste`; `GoProxy not connected offers GoProxy`; `link loads, address kept` (server `http://192.0.2.5:3080/`, link `http://192.0.2.5:3080/?token=t` → `DshSignInLoad`, serverUrl unchanged); `link on another host moves the server` (server `http://pc.lan:3080/` → serverUrl `http://192.0.2.5:3080/`); `second attempt within 60 s is a notice, force bypasses it`; `cancelled prompt is a notice`; `409 is not running`; `unknown PC is a notice` (404); `GoProxy error is a notice` (500 → message). `goproxy_api_test.dart`: `dshLogin posts to the PC's dsh/login and returns the url` (fake HTTP as existing tests; body has no `password` when null). `dsh_sign_in_view_test.dart`: shows the message; pasting `http://192.0.2.5:3080/?token=t` + Sign in calls `onLink`; a link for another host shows `"That link is for another address."` and does not call `onLink`; Try again calls `onRetry`; "Open GoProxy" only when `offerGoProxy`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3: Implement** unit, client method, view. Webview: in `onReceivedHttpError`, a main-frame 401 on a `ServerType.dsh` server with `onSignInRequired != null` sets a `_dsh` phase `working` (overlay: spinner + "Signing in to DSH…"), awaits `onSignInRequired(force: false)`; a `DshNotice` → phase `notice` shown with `DshSignInView` (`onLink` → `_restartUrl = link; _generation++`, phase none; `onRetry` → same flow with `force: true`). `signInLink`: used as `_restartUrl` in `initState`, and on `didUpdateWidget` when it changes to non-null (`_restartUrl = link; _generation++`); each time, `onSignInLinkUsed` post-frame. A successful load stop clears the phase. Home: one `DshSignIn` (`goProxyReady: () => _goProxy.isConfigured`, `fetchLink: (id) => _goProxy.withWeb(() => askGoProxyAdminPassword(context, username: _goProxy.connection.username, action: 'Sign in'), (web, pw) => web.dshLogin(id, password: pw))`); `_onDshSignIn(server, force)` runs it; `DshSignInLoad` → if `serverUrl != server.url` update the server (`copyWith(url:)`) and `_persist()`, then `setState(() => _signInLinks[id] = link)`; returns null. `onOpenGoProxy` → `_openGoProxy`. Never log the link (check `_logDebug`/debug overlay paths).
- [ ] **Step 4:** Tests pass; full suite green; analyze/format clean.
- [ ] **Step 5: Commit** `feat(dsh): sign in to DSH by itself through GoProxy`.
- [ ] **Step 6: Device check** (release build, `adb install -r`): an imported/hand-added DSH server signs in once; app restart opens without sign-in (30-day cookie). If no DSH runs on the LAN yet, ask the owner before any Set up/Restart.

## Part 2 — GoProxy PC page: DSH section, import, MCP

### Task 4: Models and client

**Files:**
- Modify: `lib/goproxy/goproxy_models.dart` (`GpMachine`), `lib/goproxy/goproxy_client.dart`
- Test: `test/goproxy/goproxy_machines_test.dart`, `test/goproxy/goproxy_api_test.dart`

**Interfaces:**
- Produces on `GpMachine`: `dshVersion` (String, '' = not installed), `dshNode`, `dshService` (`'active'|'inactive'|'failed'|''`), `dshListen` (host:port or ''), `dshWebOn`, `dshConnected`, `dshLastUsed` (DateTime?), `dshPort` (int; 0 → 3080 via getter `dshPortOrDefault`), `dshLocalOnly`, `dshMcpMachines` (List<String>), `dshMcpAllMachines`, `mcpAllMachines` (bool). Getters: `bool get dshInstalled`, `bool get dshOpenable` (`dshWebOn && !dshLocalOnly && dshListen host not loopback`), `String get dshUrl` (`'http://$dshListen/'`).
- Produces on `GoProxyClient`: `Future<bool> supportsAllPcsMcp()` — `GET /api/openapi.json` (raw text) contains `mcpAllMachines`; any error → false. (Use the client's existing raw GET; add a text variant if only JSON exists.)

- [ ] **Step 1: Failing tests**: `GpMachine parses the DSH fields` (JSON as in the spec's "GoProxy API used"); `old GoProxy JSON parses as no DSH` (no dsh keys → `dshInstalled false`, `dshOpenable false`, `dshPortOrDefault 3080`); `dshOpenable false for 127.0.0.1 listen or localOnly`; `supportsAllPcsMcp true when openapi mentions mcpAllMachines, false otherwise and on 404`.
- [ ] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** green. **Step 5: Commit** `feat(goproxy): DSH fields of Remote PCs; all-PCs MCP detection`.

### Task 5: Import DSH servers

**Files:**
- Modify: `lib/goproxy/goproxy_import.dart`
- Test: `test/goproxy/goproxy_import_test.dart`

**Interfaces:**
- Consumes: Task 3 `importedDshServerId`; Task 4 getters.
- Produces: `planPcImport` also adds/updates DSH servers; skip reasons keyed `"<PC name> DSH"` with `'DSH not installed'`, `'DSH only on the PC itself'`, `'DSH web UI not running'` — only for PCs where `dshInstalled` (a PC without DSH adds no DSH skip line). opencode handling unchanged; a PC with DSH but no opencode gets its DSH server and its existing opencode skip reason.

- [ ] **Step 1: Failing tests**: `adds a DSH server per openable DSH` (id `goproxy-dsh-pc1`, name `PC1 · DSH`, url `http://192.0.2.5:3080/`, type dsh); `matches an existing DSH server by address and keeps its name and zoom`; `updates the address when dshListen changes`; `local-only DSH is skipped with a reason`; `PC without DSH adds nothing for DSH`.
- [ ] **Steps 2–4** FAIL → implement → green. **Step 5: Commit** `feat(goproxy): import Remote PCs' DSH web UIs`.

### Task 6: PC page DSH section, Set up DSH dialog, MCP choice

**Files:**
- Modify: `lib/goproxy/ui/pc_pages.dart`, `lib/goproxy/ui/goproxy_screen.dart`
- Test: `test/goproxy/goproxy_pc_page_test.dart`

**Interfaces:**
- Consumes: Task 4; `startMachineAction(id, action, body:)` (exists) with actions `dsh-setup`, `dsh-update`, `dsh-restart`, `dsh-disconnect`; `setMcp(enabled:, password:)`, `mcp()` (exist).
- Produces: `PcPage` / `PcListTab` / `GoProxyScreen` params `Future<void> Function(GpMachine machine)? onOpenDsh` and `PcPage.onImportPcs` (`Future<String?> Function()?`). Keys: `goproxy-pc-dsh-setup` (main button), `goproxy-pc-dsh-open`, `goproxy-pc-dsh-update`, `goproxy-pc-dsh-restart`, `goproxy-pc-dsh-disconnect`, dialog `goproxy-dsh-port`, `goproxy-dsh-lan`, `goproxy-dsh-model`, `goproxy-dsh-mcp-all`, `goproxy-dsh-mcp-<pcId>`, `goproxy-dsh-mcp-none`; opencode dialog adds `goproxy-setup-mcp-all`.

Behaviour (from the spec, exact copy):
- Card title `DeepSeek Harness (DSH)`. Status: `Not checked yet` / `Offline` / `Not installed` / `Installed <v> · Node <n> · not connected to GoProxy` / `Connected to GoProxy · <last used>`; second line `Web UI on <listen>` / `Web UI only on the PC itself` / `Web UI not running`.
- Main button: `Set up DSH` (not installed) · `Connect to GoProxy` (installed, not connected) · `Open DSH` (`dshOpenable`, calls `onOpenDsh`) — when connected but not openable it reads `Set up DSH`.
- Secondary (installed): `Update DSH`, `Restart web UI`, `Disconnect` (confirm, danger: `"Stops DSH's web UI and removes GoProxy's provider and key from DSH. DSH and its chats stay."`).
- Dialog `Set up DSH`: port (default `dshPortOrDefault`), switch `Reachable from the local network` (default `!dshLocalOnly`, off shows `"codeview can't open DSH then."`), default model dropdown (same source as Setup OpenCode), AI access radio: `All PCs, also ones added later` (default) · `Only these PCs` (ticks of confirmed PCs, preset from `dshMcpMachines`) · `No access`.
- On OK: if access ≠ none and `mcp().enabled` is false → `setMcp(enabled: true, password: pw)` inside the same `withWeb` call, progress label `Turning on AI access to Remote PCs…`. Body: `{port, localOnly, defaultModel}` plus `mcpAllMachines: true` (all + supported) or `mcpMachines: [all confirmed PC ids]` (all + not supported; dialog shows `"This GoProxy gives access to the PCs it has now."`) or `mcpMachines: [ticked]` or `mcpMachines: []` (none, only when the PC had access); `adminPassword` when any access is given.
- When a `dsh-setup` or `dsh-restart` job ends ok → `onImportPcs?.call()` and a snackbar with its summary.
- opencode Setup dialog: same three-way access choice; default = `mcpAllMachines ? all : (mcpMachines.isEmpty ? none : only these)`.
- PC list: when `onOpenDsh != null` and the PC is `dshOpenable`, the row's open action offers `OpenCode` / `DSH` (popup) else opens as today.

- [ ] **Step 1: Failing widget tests** (fake client as existing tests): `DSH section shows Set up DSH for a PC without DSH`; `Connect to GoProxy when installed but not connected`; `Open DSH calls onOpenDsh when openable`; `Set up DSH sends mcpAllMachines when GoProxy supports it`; `falls back to every confirmed PC id when it does not`; `turns MCP on first when it is off`; `No access on a PC without access sends no mcp fields`; `successful dsh-setup job imports the PCs`; `Disconnect asks first`; `opencode Setup offers All PCs`.
- [ ] **Steps 2–4** FAIL → implement → green. **Step 5: Commit** `feat(goproxy): DSH section on the PC page; AI access for all PCs`.

### Task 7: Home wiring (open DSH from GoProxy)

**Files:**
- Modify: `lib/screens/home_screen.dart`
- Test: `test/screens/home_screen_test.dart` or `test/goproxy/goproxy_screen_test.dart` (where `_openGoProxyPc` is covered)

**Interfaces:**
- Consumes: Tasks 5–6.
- Produces: `_serverIndexForDsh(GpMachine)` (by `importedDshServerId`, then dsh type + host:port of `dshUrl`); `_openGoProxyDsh(BuildContext, GpMachine)` mirrors `_openGoProxyPc` (import when missing, pop, switch); passed as `onOpenDsh` and `PcPage.onImportPcs`.

- [ ] **Step 1: Failing test** `Open DSH switches to the PC's DSH server, importing it first`.
- [ ] **Steps 2–4**; **Step 5: Commit** `feat(goproxy): open a PC's DSH from GoProxy`.
- [ ] **Step 6: Device check**: PC page shows the DSH section with the owner's real PCs; import adds the DSH server; Open DSH switches to it. Running Set up/Restart only after asking the owner.

## Part 3 — DSH page features

### Task 8: Page profiles (opencode only, no behaviour change)

**Files:**
- Create: `lib/pages/page_profile.dart`
- Modify: `lib/opencode/composer_script.dart`, `lib/opencode/bottom_sheet_script.dart`, `lib/speech/insert_script.dart`, `lib/speech/read_script.dart`, `lib/speech/speech_controller.dart`, `lib/widgets/server_webview.dart`, `lib/screens/home_screen.dart`
- Test: `test/pages/page_profile_test.dart`, existing `test/opencode/*`, `test/speech/*`

**Interfaces:**
- Produces: `class PageProfile { const PageProfile({required this.composerSelector, this.hideUntilTextSelector, this.sheetSelector}); final String composerSelector; final String? hideUntilTextSelector; final String? sheetSelector; }`; `const kOpencodeProfile` (today's three selectors); `PageProfile? pageProfileFor(ServerType type)` (opencode → `kOpencodeProfile`; others null until Task 10).
- Script builders take the profile/selector with opencode defaults: `buildComposerHelperScript([PageProfile profile = kOpencodeProfile])` (no style rule when `hideUntilTextSelector` is null), `buildBottomSheetWatchScript([String selector = kOpenBottomSheetSelector])`, `buildInsertScript({..., String composerSelector = kOpencodeComposerSelector})`, `buildReadScript({String composerSelector = kOpencodeComposerSelector})`. Rename `opencodeComposerScript`/`opencodeBottomSheetScript` → `composerHelperScriptFor(ServerType)` / `bottomSheetScriptFor(ServerType)` (null when no profile / no sheet selector).
- Callers: `_voiceButtonVisible`, AI read/apply, `_processVoiceResult` insert, webview handler registration and reset, `serverUserScripts` all use `pageProfileFor(server.type)`; `SpeechController` gains `String Function()? composerSelector` used in its fallback insert.

- [ ] **Step 1: Failing test** `page_profile_test.dart`: `opencode profile holds today's selectors`; `vscode and web have no profile`; `helper without a hide selector adds no style rule`.
- [ ] **Steps 2–4**: implement; every existing opencode/speech test passes with only renames. **Step 5: Commit** `refactor(pages): page profiles for the composer features`.

### Task 9: DSH on the phone — find the selectors (report, no code)

- [ ] Install the current build; open the owner's DSH server; screenshots in portrait and landscape (cover display too): the composer area, any button row under/next to it, the model/menu pickers and other sheets opened.
- [ ] Via `adb forward` + Chrome DevTools protocol on the WebView (debuggable debug build) or a temporary debug-build-only evaluate, read the DOM of: the composer seat, the buttons row, an open menu/sheet. Record candidate `hideUntilTextSelector` and `sheetSelector`.
- [ ] Try in the WebView: append insert, replace (select all + insertText), read, Enter keydown sends (in a NEW DSH chat, one short message `codeview test`), focus guard (tap the box, type, keyboard behaves).
- [ ] Write findings to the ledger; anything that fails → report to the owner before working around it.

### Task 10: DSH profile

**Files:**
- Modify: `lib/pages/page_profile.dart`, `lib/widgets/server_webview.dart` (handler for dsh), `AGENTS.md`
- Test: `test/pages/page_profile_test.dart`, `test/opencode/composer_script_test.dart`

**Interfaces:**
- Produces: `const kDshProfile = PageProfile(composerSelector: 'div[data-composer-input]', hideUntilTextSelector: <Task 9>, sheetSelector: <Task 9>)`; `pageProfileFor(ServerType.dsh) == kDshProfile`.

- [ ] **Step 1: Failing tests**: `dsh profile targets data-composer-input`; `dsh pages get the composer helper`; `insert script for dsh selects data-composer-input`.
- [ ] **Steps 2–4**; **Step 5: Commit** `feat(dsh): dictation, AI editing and the tidy composer on DSH pages`.
- [ ] **Step 6: Device check**: dictation insert + auto-send, AI edit apply + Undo, keyboard not popping on chat open, buttons hidden until text (if a selector was found), dock steps aside for menus.

### Task 11: Docs, mock DSH page, finish

**Files:**
- Modify: `AGENTS.md` (Rules: DSH server type, sign-in, page profiles, import ids; integration section without kimi), `README.md` (features: opencode, DSH, VS Code; GoProxy DSH), `integration_test/suite/mock_web_server.dart` (fake DSH: `/` 401 without cookie `dsh-auth-x`, `/?token=good` → Set-Cookie + 303 `./`, page with `div[data-composer-input][contenteditable]`)
- [ ] Analyze, format, full tests green; release build compiles (`flutter build apk --release --config-only` then `cd android && ./gradlew -q assembleRelease`).
- [ ] **Commit** `docs: DSH in codeview`. Ask the owner before running the on-device suite.
