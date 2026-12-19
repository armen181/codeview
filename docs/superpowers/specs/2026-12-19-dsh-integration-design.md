# DeepSeek Harness (DSH) in codeview; kimi removed

Agreed in conversation on 2026-12-19. DSH facts checked in DSH's own code
(0.2.2-rc.1 installed on the dev PC, 0.3.0-rc.4 from npm, the version
GoProxy installs) and in GoProxy's DSH work of 2026-12-19
(go-proxy `docs/superpowers/specs/2026-12-19-dsh-remote-pcs-design.md`,
`docs/API.md`, `docs/runbook.md`).

## Why

The owner runs coding agents on their PCs and uses codeview as the one phone
app for them. GoProxy can now install and run DeepSeek Harness (DSH) on a
Remote PC, with a web UI. DSH replaces kimi as the second agent next to
opencode. It should feel like opencode does in codeview: in the drawer, full
screen, signed in by itself, with dictation, AI editing and the tidy composer.
Setting DSH up from codeview should also give it GoProxy's "AI access to
Remote PCs" (MCP) without manual steps.

## Goals

1. A DSH server type. Opening a DSH server shows its web UI and signs in by
   itself when DSH asks; no password or token to type.
2. Kimi removed completely (type, form, auto-login, icon, texts, docs, tests,
   device scripts).
3. On codeview's GoProxy PC page: a DSH section (status; Set up, Connect,
   Update, Restart, Disconnect, Open) with live progress, like opencode's.
4. Setup gives DSH an MCP key for all Remote PCs, including PCs added later,
   and turns GoProxy's MCP server on when it is off.
5. Import from GoProxy adds each PC's DSH web UI to the drawer, next to its
   opencode server.
6. All opencode page features work on DSH pages: push-to-talk dictation into
   the chat box (insert, auto-send), AI editing (read, replace, undo), no
   keyboard pop-up from the page focusing the box by itself, the bottom
   buttons hidden until the box has text, the dock stepping aside while a
   menu or sheet is open.

## Non-goals

- Opening DSH through GoProxy's DSH gateway (`/dsh/open`, port 4882). Its
  sign-in ends when GoProxy's web login has been idle 2 hours (DSH use does
  not count), which would cut chats off in codeview.
- GoProxy's quota pill inside DSH. It shows numbers only through the
  gateway; codeview's drawer already shows GoProxy's 5h/7d usage.
- DSH's own API (`/connect`, remote mux). Windows PCs. Changes to DSH.
- DSH bound to "this PC only" (127.0.0.1): codeview cannot reach it directly.

## Anti-goals

- Storing, logging or showing DSH's login token. It is only loaded once.
- Changing a DSH page beyond what codeview does to opencode today: its own
  style element and one class on `<html>`, the focus guard, read-only
  watchers, and the insert/read scripts. Plain web pages and VS Code are
  never touched.
- Breaking any opencode feature while making them work for two page types.
- Saved servers disappearing silently.
- Retrying a rejected GoProxy admin password (failures count toward
  GoProxy's login lockout).

## Constraints

- codeview `AGENTS.md`: deps limited to flutter_inappwebview and
  shared_preferences (runtime); no new dependencies. Commits with the local
  identity; no push without the user.
- GoProxy: web-login-only steps (setup actions, `/dsh/login`) go through
  `GoProxyController.withWeb` (remembered admin password, else ask; the
  10-minute password re-check). Device-token reads for status.
- Pages and the tunnel (VPN) rules apply to DSH servers unchanged: they are
  servers on the PC's LAN address like imported opencode servers.

## Facts the design rests on

DSH web UI (`@deepseek-ai/dsh-client-connection`, `BrowserAuth`):
- Without a valid cookie, `GET /` answers **401**, `text/plain`, no
  `WWW-Authenticate` ("dsh web authentication required; reopen the URL
  printed by dsh web.").
- `GET /?token=<launch token>` sets the cookie `dsh-auth-<sha256(host:port)>`
  (HttpOnly, `SameSite=Strict`, 30 days) and answers 303 to `./`. The cookie
  is bound to the Host the browser used (host:port) and survives DSH
  restarts; the launch token is new at every start.
- A Host other than the bound address gets 403 unless DSH was started with
  `--trusted-host` (GoProxy adds it for a PC added by name).

DSH page (0.3.0-rc.4, `dsh-client-ui-conversation`):
- The chat box is a Lexical editor: `div[data-composer-input]`,
  `role="textbox"`, `contenteditable`, `data-lexical-editor="true"`. The
  placeholder is a separate `div[data-composer-placeholder]`, so the box's
  `textContent` is only the user's text.
- Enter (no Shift) goes through DSH's composer keymap and sends; Shift+Enter
  is a new line. The send/stop button is `button[aria-busy]` with
  `data-sending` while sending.
- DSH focuses the box itself in several places (`focusDraftEditor`, after a
  quote is inserted, Lexical's selection sync), as opencode does.
- The composer sits in `div[data-composer-seat]`
  (`data-conversation-region="composer"`).

GoProxy API used (`docs/API.md`):
- PC JSON (`GET /api/machines`, `/api/machines/{id}`): `dshPort`,
  `dshLocalOnly`, `dshUserID`, `dshMCPMachines`, and in `status`:
  `dshVersion`, `dshNode`, `dshService`, `dshListen` (host:port), `dshWebOn`,
  `dshConnected`, `dshLastUsed`.
- `POST /api/machines/{id}/actions/dsh-setup`
  `{port?, localOnly?, defaultModel?, mcpMachines?, adminPassword?}` → 202
  `{jobId}`; `dsh-update`, `dsh-restart {port?, localOnly?}`,
  `dsh-disconnect` → 202 `{jobId}`; jobs via the existing jobs endpoint.
- `POST /api/machines/{id}/dsh/login {password?}` → `{url}` (the current
  login link, `http://<listen>/?token=…`); 409 `{error}` when DSH is not
  installed or not running. Web login only.
- Setup with MCP needs GoProxy's MCP server on (`PUT /api/mcp`), else 400
  "turn on AI access to Remote PCs (MCP) in Settings first".
- Requested of GoProxy on 2026-12-19 (a separate change, prompt given to
  the owner): MCP keys with `allMachines`; setup and dsh-setup accept
  `mcpAllMachines: true`; the PC JSON adds `mcpAllMachines` and
  `dshMCPAllMachines`. GoProxy ignores unknown request fields, so codeview
  cannot tell an older GoProxy from the request alone (see Part 2).

## Approaches considered

**Opening DSH.** (a) Directly on the PC with DSH's own 30-day cookie,
renewed through GoProxy's `/dsh/login` when DSH answers 401 — picked by the
owner: works like imported opencode servers, long sessions, no GoProxy
change. (b) Through GoProxy's gateway: one-time link, the sign-in dies with
an idle GoProxy login (2 h), quota pill works; rejected for codeview.

**Bringing opencode's features to DSH.** (A) One "page profile" per page
type (where the chat box is, which buttons to hide, which menus to watch,
how to send) that every feature reads — picked by the owner: one place to
fix when a page changes. (B) A separate copy of each script for DSH: double
maintenance. (C) Guessing the chat box on any page: would touch plain pages;
rejected.

**MCP for PCs added later.** (A) GoProxy keys covering all PCs, including
later ones — picked by the owner; GoProxy change requested separately.
(B) codeview ticks all current PCs; a new PC needs Setup again on every PC,
restarting their DSH.

## Design

Three parts, each releasable on its own, built in this order.

### Part 1 — DSH server type, automatic sign-in, kimi removed

**Server type.** `ServerType` becomes `opencode`, `dsh`, `vscode`, `web`.
DSH servers store name and URL only (no password, no token). Icon: a
distinct Material icon (builder's choice) next to opencode's
`terminal_rounded`.

**Saved kimi servers.** `Server.fromJson` reads type `kimi` as `web` and
drops the token: the entry stays as a plain page the user can delete. (The
current fallback would make it an OpenCode server, which is wrong.)

**Kimi removal.** The kimi type, the form's token field, the token
auto-fill (`_maybeAutoLoginKimi`), drawer icon and empty-state text, docs
(AGENTS.md, README.md, IMPROVEMENTS.md where kimi is a server type),
tests, the integration mock's kimi pages and the device setup (`Kimi Real
:58627` in `setup_real_servers_test.dart`, `tool/setup_device.sh`). Model
ids that contain "kimi" (e.g. `kimi-k3` in `goproxy_catalog.dart`) are
model names, not the server type, and stay.

**Form.** Types: OpenCode · DSH · VS Code. For DSH the form asks for the
web UI address; helper text says a DSH login link (with `?token=`) may be
pasted. A pasted link is split: the server keeps `scheme://host:port/`, and
the token link is loaded once for sign-in and never stored.

**Sign-in.** A main-frame HTTP 401 on a DSH server is DSH asking for
sign-in (DSH sends no `WWW-Authenticate`, so the Basic-auth path never
runs). The logic lives in a small testable unit (not in the webview widget),
used by `ServerWebView` through a callback:

1. **GoProxy-linked server** (imported, id `goproxy-dsh-<pcId>`) and
   GoProxy connected: show a "Signing in to DSH…" overlay on the page,
   `withWeb` → `POST /api/machines/{pcId}/dsh/login`, then load the
   returned link in that server's webview through the reliable first-load
   path (the `_restartUrl` / recreate mechanism). DSH sets its cookie and
   redirects to `./`.
   - If the link's host:port differs from the server's URL (the PC's
     address changed), the server's URL is updated to the link's
     `scheme://host:port/` first (the cookie is bound to host:port).
   - 409 (DSH not installed or not running): a notice "DSH isn't running on
     <PC>" with "Open PC page".
   - Password asked and cancelled, or any other error: a notice with the
     error and "Sign in again".
2. **Not linked, or GoProxy not connected:** a notice "Sign in to DSH" with
   a field to paste DSH's login link (validated: same host:port as the
   server, has `token`), and "Connect GoProxy" when GoProxy is not set up.
3. **Loop guard:** at most one automatic sign-in per server per 60 s. A 401
   right after an automatic sign-in shows the notice instead of trying again.

The token link is never written to prefs, logs or the debug overlay. A 401
on a sub-resource (DSH's own API calls, websocket) is left to the page;
codeview reacts to the main frame only. Other 4xx/5xx keep today's
behaviour (load-failed view).

### Part 2 — GoProxy PC page: DSH section, import, MCP

**Models and client.** `GpMachine` gains the DSH fields listed above plus
`dshMcpAllMachines` and `mcpAllMachines`. `GoProxyClient` gains
`dshSetup`, `dshUpdate`, `dshRestart`, `dshDisconnect` (→ job id) and
`dshLogin` (→ URL); all through `withWeb`.

**DSH section** on the PC page, after OpenCode:
- Status line: version and Node, Connected / Not connected, web UI on
  `<listen>` / only on this PC / not running, last used.
- Main button: "Set up DSH" (not installed), "Connect to GoProxy"
  (installed, not connected; the same dsh-setup action), else "Open DSH"
  (web UI on the LAN; opens the drawer server, importing it first).
- Secondary: Update DSH, Restart web UI, Disconnect (with a confirm).
- Progress through the existing job view; 409 (another action running) as
  for opencode.

**Set up DSH dialog:** port (the PC's current, else 3080), "Reachable from
the local network" (default on; turning it off warns that codeview can't
open DSH then), default model (the PC's models, as Setup OpenCode), and
"AI access to Remote PCs": **All PCs, also ones added later** (default on)
or a pick list of PCs (as Setup OpenCode's ticks), or none.
- When access is chosen and GoProxy's MCP server is off, codeview turns it
  on (`PUT /api/mcp {enabled: true}`) before the setup action and shows
  that in the progress.
- GoProxy support for "all PCs" is detected from GoProxy's API description
  (builder's call, 2026-12-19): `GET /api/openapi.json` mentions
  `mcpAllMachines` (checked once per GoProxy connection, cached). The PC
  JSON can't tell: the GoProxy change sends `mcpAllMachines` /
  `dshMCPAllMachines` only when true (omitempty, branch
  `feature/mcp-all-pcs`). Supported → codeview sends
  `mcpAllMachines: true`. Not supported → it sends `mcpMachines` with every
  current PC id and the dialog says "this GoProxy gives access to the PCs it
  has now" (never a setup that silently gives no access).
- Setup OpenCode's dialog gets the same "All PCs" choice; its default stays
  the PC's current setting.

**After Set up / Connect / Restart succeeds**, codeview re-imports that PC
so its DSH server is in the drawer (added, or its address updated).

**Import** (`planPcImport`), per PC, independently:
- opencode server: as today.
- DSH server when `dshWebOn`, not `dshLocalOnly`, and `dshListen`'s host is
  not loopback: `ServerType.dsh`, URL `http://<dshListen>/`, id
  `goproxy-dsh-<pcId>`, name `<PC name> · DSH`. Matched by id, then by
  type + host:port; a match keeps its name, zoom and other settings.
- Skip reasons in the summary: "DSH not installed", "DSH only on the PC
  itself", "DSH web UI not running".

**PC list:** "Open" offers OpenCode and DSH when the PC has both.

### Part 3 — DSH page features through page profiles

**Page profile.** One immutable description per page type, looked up by
`ServerType` (null for VS Code and plain pages, which get nothing):
- composer selector;
- bottom-buttons selector to hide until the box has text (nullable);
- open-menu/sheet selector for the dock to step aside (nullable);
- send key (Enter for both).

Every feature reads the profile instead of checking for opencode: the
composer helper (focus guard + buttons-only-with-text), the sheet watcher
and its JS handler, the insert and read scripts, the PTT dock visibility
(`_voiceButtonVisible`), AI editing, and the "Could not insert" message.
The opencode profile holds today's selectors exactly; opencode behaviour
must not change (its existing tests stay green unchanged except for
call-site renames).

**DSH profile:** composer `div[data-composer-input]`; send Enter. The other
two selectors are decided on the phone first (below). It covers DSH 0.3 and
newer only (builder's call: GoProxy installs `@deepseek-ai/dsh@latest`,
0.3.0-rc.4 today); unlike opencode, no older composer needs supporting.

**First step of Part 3, on the phone with a real DSH (0.3.0-rc.4 or newer),
before writing the DSH profile:**
- screenshots of DSH in portrait and landscape: which bottom buttons show
  on a phone, and whether hiding them until the box has text matches
  opencode's touch bar (if DSH has nothing comparable, that selector stays
  null);
- which element DSH's menus and sheets use on a phone, for the dock;
- that insert (append), replace (select all + insertText), read, and
  Enter-to-send all work in Lexical inside Android WebView;
- that the focus guard does not break typing after the user taps the box.
If a check fails, report it to the owner with what was seen before working
around it.

## Testing

- Unit: `Server` JSON (kimi → web; dsh round-trip), page-profile scripts
  for both profiles (as `composer_script_test`), import plan with DSH cases,
  the sign-in unit (401 → link → load; host change; 409; loop guard; not
  linked).
- Widget: server form (DSH, pasted link), PC page DSH section and dialog
  with a fake `GoProxyClient` (MCP off → turned on; all-PCs vs. old
  GoProxy fallback), home screen PTT visibility on DSH, webview sign-in via
  `HomeScreen.webViewBuilder` fakes.
- On-device suite: the mock server gains a fake DSH page (401 without
  cookie, `/?token=` → cookie + 303, a contenteditable
  `[data-composer-input]`). The suite wipes prefs: run only with the
  owner's OK.
- Manual on the phone after each part, with the owner's real DSH.

## Left to the builder

File and class names, the icon, the overlay and notice look (follow
existing codeview patterns), how the sign-in unit plugs into the webview,
version numbers. Releases only when the owner asks.
