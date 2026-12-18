# codeview — Design Spec

Date: 2026-08-13
Status: Approved (design presented in chat, 2026-08-13)

## Goal

A simple Android-only Flutter app that displays the **kimi/opencode web UI**
(`kimi server run` / `opencode serve`) full-screen inside a webview — one
webview per configured server — with a swipe-in left drawer to manage
(select / add / edit / delete) servers.

**Explicit non-goals** (user requirement): no content modification, no
formatting, no JS injection, no URL rewriting, no chat client features.
The webview renders the remote page exactly as served.

## Key decisions

- **Engine: `flutter_inappwebview` 6.1.5** (latest stable; verified 6.2.0-beta.3 lacks it too). The per-webview data-store API (`WebViewData`/`InAppWebViewDataStore`) exists only on unreleased master, and `incognito` mode wipes the app-global cookie jar — so per-server session isolation is NOT possible with released packages.
- **v1 session model: multiple live webviews on the shared cookie jar.** Each server keeps its own `InAppWebView` alive in an `IndexedStack`; sessions persist (Android's global cookie/localStorage store survives restarts). Known limitation: two cookie-auth servers on the SAME host (cookies ignore ports) share cookies. Not an issue for the intended kimi (token) + opencode (HTTP Basic — no cookies) pairing; revisit by upgrading to inappwebview 7.x when it releases and switching to per-server data stores (small scoped change).
- **Auth: per-server type (kimi | opencode) drives the auth fields, manual
  fallback.** The form's type selector shows a **Token** field for kimi
  (the web UI's login form is auto-filled on load, best effort) and a
  **Password** field for opencode (username is always `opencode`,
  hardcoded). Stored plaintext in prefs (LAN tool). OpenCode HTTP Basic
  challenges are answered with the stored password on the first challenge;
  on a repeat challenge (rejected) or when no credentials are configured,
  a manual-login dialog is shown. Nothing is stored by the dialog itself.
- **State: deliberately simple.** `shared_preferences` for the server list (JSON), plain widgets + `setState`/`ValueListenable`. No Riverpod, no Drift, no codegen.
- **Multiple live webviews** kept alive in an `IndexedStack` → instant switching, sessions preserved in memory.

## Architecture

```
lib/
  main.dart                     — entry: loads store, runs app
  models/server.dart            — Server {id, name, url} + JSON codec
  data/server_store.dart        — load/save server list (shared_preferences)
  screens/home_screen.dart      — Scaffold: Drawer + IndexedStack of webviews + empty state
  screens/server_form_sheet.dart— add/edit server bottom sheet
  widgets/server_webview.dart   — InAppWebView bound to one Server
```

- **Server** — `id` (timestamp-based), `name`, `url`. JSON-serializable, immutable.
- **ServerStore** — async `load() -> List<Server>`, `save(List<Server>)`,
  used directly by HomeScreen (load once on init, save after every mutation);
  no listener API.
- **HomeScreen** — holds `List<Server>` + `activeIndex`. Body:
  - servers empty → empty state with "Add server" button
  - otherwise → `IndexedStack` of `ServerWebView`s (one per server, keyed by
    server id)
  - `Drawer` (edge swipe) lists servers: name + url, active highlight, tap
    selects; trailing edit / delete buttons; header `+` add
  - the drawer opens by a rightward swipe ANYWHERE on the webview (a
    full-area horizontal-drag detector, like codesync's drawer; no
    hamburger button)
- **ServerWebView** — `InAppWebView` loading `server.url` with default
  settings, no script handlers, no URL rewriting. Sessions live in the app
  cookie jar (shared; see known limitation above). Deleting a server just
  removes it from the list.

## Data flow

`main.dart` → `ServerStore` (prefs) → `HomeScreen` state
(load on init, persist on every mutation) → webviews keyed by server id.

## Platform config (Android only)

- `INTERNET` permission in manifest
- `android:usesCleartextTraffic="true"` — servers are plain-HTTP on LAN
- minSdk 24 (flutter_inappwebview requirement)
- Package/application id: `com.codeview.codeview` (to be confirmed at scaffold)

## Error handling

- Malformed URL / load failure → `onReceivedError`/`onHttpError` shows a
  simple in-webview placeholder with "Reload" button.
- Corrupt prefs JSON → fall back to empty list (no crash).

## Testing

- Unit: `Server` JSON round-trip; `ServerStore` load/save with mocked
  `SharedPreferences`.
- Widget: empty state; drawer add → form sheet → server appears; select
  switches active server; delete with confirm removes it (webview itself
  mocked out — it cannot run in the widget-test environment).

## Out of scope (future)

Credentials storage, auto-login, iOS/desktop, content injection, reconnect
logic, multiple layouts, per-server cookie isolation (requires
flutter_inappwebview 7.x data stores when released).
