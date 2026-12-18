# GoProxy integration — design

_2026-12-18 · requested: "integrate go-proxy into codeview: statistics,
providers, remote PCs, even remote-PC MCP, automatically configure opencode
web UI … deep investigation, then start integrating"._

## What GoProxy is (investigated)

`/home/armen/IdeaProjects/go-proxy` — a single-user Go daemon (`goproxyd`)
in front of three LLM providers (OpenCode Go, Command Code GOAT,
Open-Design) with account failover.

- **Proxy listener** `:4880`: OpenAI/Anthropic-compatible
  (`/v1/chat/completions`, `/v1/messages`, `/v1/responses`, `/v1/models`),
  provider-scoped variants, `/healthz` (public), `/skill.md`, opencode
  device sign-in (`/console/*`), MCP for Remote PCs on `POST /mcp`.
- **Admin listener** `:4881`: web UI + REST/SSE (`/api/*`, OpenAPI at
  `/api/openapi.json`, public). Designed to also serve a **phone app**
  (`docs/API.md`): device tokens `gpx_…` (`POST /api/tokens`) with the same
  rights as the admin login EXCEPT: config import, opencode public URL,
  every Remote-PC write/open (actions, web UI, password, terminal), opencode
  sign-in approvals → 403 "web login required".
- **Remote PCs** over SSH: status checks, "Setup OpenCode" (install,
  connect to GoProxy, default model, web UI on the LAN at port 49374 with
  user `opencode` + a password GoProxy sets). Reading that password:
  `POST /api/machines/{id}/webui/password` — web login + admin password
  re-check when the last entry is > 10 min old.
- **MCP** (off by default): tools `list_pcs`, `run_command`,
  `get_ssh_access` behind per-client keys with PC allow-lists; managed with
  a web login.
- **Stats**: health of the last 5 min (level green/amber/red, speed, TTFT),
  totals per window, per-provider 5h/7d limits, failed requests + "clear
  errors", sessions with peak-hour pause, SSE live events.

## What codeview is today (relevant parts)

Webview shell for kimi/opencode/VS Code UIs; servers in a drawer; native
Settings tabs (Voice Input, Gestures, VPN, Display, AI Editing); AI editing
via any OpenAI-compatible endpoint; opencode servers auto-login with HTTP
Basic (`opencode` + stored password); no new dependencies allowed
(`dart:io HttpClient` only).

## Goals

1. **One-time connect**: address + admin password once → codeview mints its
   own device token (`codeview on <device>`) and FORGETS the password.
2. **Auto-configure opencode web UIs**: during connect (password still
   fresh) every Remote PC whose opencode web UI is on the LAN becomes an
   OpenCode server in codeview with its password pre-filled (auto-login).
   Re-import later asks for the admin password again (never stored).
3. **AI editing through GoProxy**: one tap creates a GoProxy API user
   `codeview` and configures Settings > AI Editing (endpoint
   `:4880/v1/chat/completions`, its token, a model from `/v1/models`).
4. **Native GoProxy screen** (drawer → GoProxy): Overview (health, routing
   pause/resume, accounts with quota meters, "all limited" banner), Stats
   (window totals, provider limits, failed requests, clear errors),
   Sessions (pause/resume), PCs (status, open its opencode in codeview,
   import).
5. **Drawer status row**: live health dot + one-line summary.

## Non-goals (this phase)

Remote-PC writes (setup/install/web-UI toggles), terminal, MCP key
management — they need a web login; for them the screen links to GoProxy's
own web UI (phone layout) opened as a codeview tab. SSE live stream (phase
2; phase 1 polls while visible).

## Anti-goals

Never store the admin password. Never send GoProxy tokens to anything but
the configured GoProxy host. No new dependencies. LAN-only TLS tolerance
(`tls_trust.dart`) stays as is.

## Approaches considered

1. **Open GoProxy's web UI in a tab** — zero code, but no auto-config, no
   AI wiring, separate login, no drawer status.
2. **Native client on the documented phone API (picked)** — device token
   for monitoring + safe writes; web login only transiently for the steps
   that require it (token mint, PC password import, API user).
3. **Store the admin password / session** — full Remote-PC control from
   the phone, but stores the most powerful credential in plaintext prefs;
   rejected (approach 2 asks again when needed).

## MCP — proposal, not built

Useful uses of the Remote-PC MCP from the phone are thin: codeview's AI
editor does not call tools. The valuable step is on the GoProxy side: let
"Setup OpenCode" also register the `goproxy-pcs` MCP server in the PC's
opencode (key per PC), so the opencode UIs codeview opens can operate the
other PCs. Proposed as a go-proxy change; codeview then only shows the MCP
on/off state.

## Built (phase 1, 2026-12-18)

- `lib/goproxy/`: address parsing, `GoProxyClient` (dart:io, LAN-only TLS
  tolerance, token scrubbed from errors), parsers for state / stats /
  provider limits / failed / sessions / machines (shapes verified against
  the Go structs), connect flow, PC import planner, AI-editing setup,
  `GoProxyController` (drawer status, no background polling).
- UI: Settings > GoProxy (connect, import PCs, use for AI editing, open
  GoProxy web UI, disconnect = revoke token); drawer row with health dot;
  GoProxy screen (Overview / Stats / Sessions / PCs) polling every 15 s
  while open; "Open" on a PC jumps to its server (imports first if
  needed).
- AI provider preset `goproxy`.

## Next (proposed)

1. **MCP for the opencode UIs** (go-proxy change): "Setup OpenCode" also
   registers `goproxy-pcs` in the PC's opencode with a per-PC key, using
   GoProxy's existing safe config-edit code (backup, atomic write). Then
   every opencode opened in codeview can list PCs / run commands on them.
   Doing it from the phone over `run_command` would mean shell-editing
   JSON on remote PCs — rejected as fragile.
2. **SSE live updates** (`GET /api/events` with the Bearer header):
   instant drawer dot, `all.limited` / `machine.updated` notices.
3. **PC actions from the phone** (setup, web UI on/off, model choice) with
   the ask-once admin password and job progress (`machine.job` + jobs
   route).
4. **Usage of the codeview user** (per-user stats filter) next to AI
   editing.

## Phase 2 — full web-UI parity (2026-12-18, "I need all functionality")

Scope changed from the phase-1 non-goals: every page of GoProxy's web UI
is now native (inventory: web/app.js, verified routes and wire shapes).

- Web login on demand: `GoProxyController.withWeb` asks the admin
  password, keeps the 24 h session in memory only, answers the 10-minute
  re-check by asking again and resending `{password}`.
- Remote PCs: list with auto-check, Add-PC wizard (host key, install key
  with SSH password once or by hand), PC page (key confirmation, setup,
  single steps, live job log, models, wait for first answer, web UI
  on/off/port/new/show password, usage, activity, remove), terminal
  (xterm.js from GoProxy, ticket natively, binary frames, resize JSON,
  phone key bar, sticky Ctrl, paste).
- Statistics: 1 h/24 h/7 d/All, user filter, KPIs, activity chart
  (tokens/output/requests/speed), provider limits with window requests
  and CSV, sessions table + per-session chart, models, users, failed with
  clear/undo/show cleared.
- Dashboard, Sessions (defaults, subagents, pause-hours editor in local
  time), Accounts (groups, add/edit/test/order/pause/VPN/key reveal,
  Open-Design probe and sign-in), Users, Routing, Models (best price,
  Show in opencode), Settings (all cards + Advanced JSON for settings the
  web UI has no control for), Request log (inspect, replay), opencode
  sign-ins, MCP (keys with setup snippets), daemon log, API tokens,
  export/import.
- Live: SSE stream with the device token; notices for all-limited,
  rate-limited/invalid accounts and cache-guard stops.

Not ported: file download/upload (exports copy to the clipboard; import
and .ovpn are pasted — no file-picker dependency allowed).

