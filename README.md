# codeview

An Android app for working with coding agents from your phone. It opens the
web UIs of your **opencode**, **DeepSeek Harness (DSH)** and **VS Code
(code-server)** servers full screen, one per server, and adds what a phone is missing:
push-to-talk dictation, an AI assistant that edits what you dictated, a VPN
client, and a native client for [GoProxy](https://github.com/armen181/go-proxy).

Built with Flutter for Android 7.0+ (API 24): phones, tablets and
foldables. Developed and tested on a Samsung Galaxy Z Fold (both screens).

## Screenshots

| opencode with the push-to-talk button | Server list and quick controls | GoProxy overview |
|:---:|:---:|:---:|
| <img src="docs/screenshots/opencode.png" width="240" alt="opencode web UI with the push-to-talk button"> | <img src="docs/screenshots/drawer.png" width="240" alt="Left menu: servers, page tools, VPN, GoProxy usage"> | <img src="docs/screenshots/goproxy-overview.png" width="240" alt="GoProxy overview: health and the last 24 hours"> |

| GoProxy statistics | GoProxy Remote PCs |
|:---:|:---:|
| <img src="docs/screenshots/goproxy-stats.png" width="240" alt="GoProxy statistics: activity chart"> | <img src="docs/screenshots/goproxy-pcs.png" width="240" alt="GoProxy Remote PCs with terminal and open buttons"> |

<sub>The opencode session list is blurred.</sub>

## Install

Download `codeview-vX.Y.Z.apk` from
[Releases](https://github.com/armen181/codeview/releases) and open it on the
phone (allow installing from your browser or file manager when Android asks).

## What it does

### Servers

- Each server is a full-screen webview of its web UI, rendered exactly as
  served. Swipe right from the top area to open the server list, swipe at
  the bottom to move to the next server: the page follows the finger, and a
  short flick is enough. codeview opens with the server you left.
- Server types: **opencode** (HTTP Basic login, filled in automatically),
  **DSH** (DeepSeek Harness; signs in with DSH's login link, renewed through
  GoProxy by itself), **VS Code / code-server** (password form login),
  **Terminal** (a shell on one of GoProxy's Remote PCs) and plain web pages.
- The left menu lists the servers from the bottom up, near the thumb, each
  with the logo of its web UI (opencode, DeepSeek Harness, VS Code), its name
  and address; the ⋮ menu (or a long-press) edits, copies the address,
  changes the order or deletes. Pages opened in the browser are apart from
  them, at the top. While the menu is open, a dot shows which PCs answer. Below the
  list: reload, PC mode (desktop layout), text size, and a strip with the
  VPN switch, GoProxy, the browser panel and Settings.
- Adding a server takes an address like `192.168.1.10:4096`. **Check** asks
  it, chooses the server type from the answer and tries the password.
- A long press on codeview's icon lists the first four servers; one of them
  can be dragged to the home screen.
- E-mail and phone links ask first, then open the phone's app for them.
- Links to other sites open as temporary tabs in the app, with a small
  browser panel (back, forward, bookmarks, address field). Back (or ✕)
  closes a tab and returns to the page it came from; *Undo* brings it back.
  A link or bookmark to one of your servers opens on that server's page.
- HTTPS: self-signed certificates are accepted only for local-network
  hosts and your configured servers; public sites keep full validation.

### opencode and DSH on a phone

- The message box is never focused by the page itself (opening a session or
  leaving a subagent no longer pops up the keyboard); tap it to type.
- The buttons under the message box (opencode's `+ / @ !`, Send/Stop; DSH's
  +, access mode, model, Send) show only while it has text; DSH keeps them
  while Stop is shown.
- The dictation buttons slide away while a bottom sheet or menu is open.

### Push-to-talk dictation

- Hold the mic button on the right edge to dictate into the opencode or DSH
  message box; release to insert. A live preview shows what was heard.
- Slide up while holding to let go and speak hands-free; a touch ends it.
- The text goes to the server it was spoken to, also when you switched
  meanwhile. When it cannot be inserted it is shown with "Insert as text" and
  "Copy"; **Dictated** in the menu has the last ten (until the app closes).
- In a terminal the text is typed at the prompt. codeview never presses Enter
  there, so you read a command before it runs.
- Recognition is online (Google's speech service), works on any Android
  device, with your chosen languages. Long dictations are fine.

### AI editing assistant

- When the message box already has text, a dictated sentence can be an
  editing instruction instead ("fix the grammar", "make the last line a
  question"). An LLM rewrites the text; light fixes apply by themselves
  (with Undo), bigger changes show a card to accept, refine by voice or
  reject. The AI never answers your message, it only edits it.
- Providers: GoProxy, OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter,
  Ollama, LM Studio, vLLM, any OpenAI-compatible endpoint. Settings has a
  "Test connection" button.

### VPN

- Built-in OpenVPN client: import an `.ovpn` profile with its user name and
  password; the servers wait for the tunnel when the VPN is on, and load
  fresh once it is up. While it is off, a PC that only answers through it
  shows a notice (with Turn VPN on) instead of its page. The VPN
  notification has a Disconnect button.
- A lost connection is dialed again for as long as it takes, and at once
  when you come back to codeview. Only a refused login or a refused
  permission stops it; the pill at the top left says why when you tap it.

### GoProxy

Connect once in **Settings → GoProxy** with the GoProxy address and admin
password. codeview keeps its own device token; the admin password is kept
only when you tick "Remember on this phone", encrypted with a key in the
phone's keystore. Then:

- the left menu shows GoProxy's health and the 5-hour and 7-day usage of the
  account that answers next;
- **Import to codeview** lists your Remote PCs, and you tick what becomes a
  server: opencode (when its web UI is on the network, with its password
  filled in), DeepSeek Harness (DSH) and a terminal. DSH signs in by itself,
  and opens through GoProxy when it answers only on the PC itself. What you
  do not tick stays as it is; an import never deletes a server;
- a terminal in the server list stays connected while you look at other
  servers, and goes on in the same session for 24 hours. **Show as server**
  on an open terminal puts it there, too;
- a PC's page sets up, updates, restarts or disconnects DSH, and gives DSH
  and opencode on the PC AI access to all your Remote PCs (MCP), PCs added
  later included. When the PC is working, codeview asks first: do it now, or
  when the PC is idle. *Update everything* does all PCs at once;
- **Models** shows every model once, the most used first, with each
  provider's price and the account that answers next;
- **Routing** says who answers a request and why, and holds the order, the
  exceptions for single models and what happens when quota runs low;
- AI editing can go through GoProxy with its own API user;
- the GoProxy screen has everything of GoProxy's web UI: overview,
  statistics, sessions, Remote PCs (setup, models, web UI, a terminal
  that goes on when the phone sleeps),
  accounts, users, routing, models, settings, request log, sign-ins, MCP
  keys, notifications and the daemon log. A tap on a request shows all of
  it, with the full error to copy.

Models, Routing, the list of open requests and opening DSH through GoProxy
need a GoProxy newer than 1.0.0; with an older one codeview says so.

### Settings

Voice Input · Gestures · VPN · Display (light or dark, keep the screen
awake) · AI Editing (each provider keeps its own model and key) · GoProxy.

## Privacy

Everything stays on the phone, in the app's private storage: server
passwords and tokens, the AI API key, VPN credentials and the GoProxy device
token (stored unencrypted, like browser-saved passwords). Dictated audio is
sent to Google's speech service; text sent for AI editing goes to the AI
provider you configured. There is no analytics and no account.

## Build from source

Requires Flutter 3.44 (stable) and the Android SDK.

```bash
flutter pub get
flutter analyze
dart format --output=none --set-exit-if-changed .
flutter test
flutter build apk --release
```

Release APKs are signed with the debug keystore, as are local builds.
On-device integration tests and helper scripts are described in
[AGENTS.md](AGENTS.md).

## Releases

Pull requests run the checks only. Pushing a version tag (`vX.Y.Z`) builds
one signed APK and publishes it as that release:

```bash
git tag v1.0.1 && git push origin v1.0.1
```
