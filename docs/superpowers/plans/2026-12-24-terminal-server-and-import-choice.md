# Terminal as a server, and import choice: plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans.

**Goal:** a Remote PC's terminal is an entry of the server list, and the user picks what to import from GoProxy.

**Architecture:** `TerminalPage` learns to live in the list (`inList`, `shown`) and `HomeScreen` builds it for `ServerType.terminal`. The import is split into what GoProxy offers (`pcImportItems`), the choice (`showPcImportSheet`) and the merge of the chosen items (`planPcImport`).

**Tech Stack:** Flutter 3.44, flutter_inappwebview 6.1.5, flutter_test. No new packages.

**Spec:** `docs/superpowers/specs/2026-12-24-terminal-server-and-import-choice-design.md`

## Global constraints

- Ids: `goproxy-<pc>`, `goproxy-dsh-<pc>`, `goproxy-terminal-<pc>`; name `<PC> · Terminal`.
- Saved JSON stays readable by older versions (an unknown type opens as opencode).
- Web-login steps go through `GoProxyController.withWeb`; no ticket or password is stored or logged.
- Dictated text is never written to a log.
- Each task ends green on `flutter analyze`, `dart format`, `flutter test`. Local commits only.

## Review focus

1. All terminals have GoProxy's address: a second PC's terminal must not replace the first (task 4).
2. A hidden terminal must not open a password prompt (task 1).
3. GoProxy moved or was disconnected: new page at the new address, or a notice (task 2).
4. The kept shell ended meanwhile: coming back starts a new one (task 1).
5. Dictation with line breaks, or into a closed terminal: no Enter; the text is offered (task 3).

### Task 1: `TerminalPage` can live in the list

Files: `lib/goproxy/ui/terminal_page.dart`; `test/support/fake_web_pages.dart`; `test/goproxy/goproxy_terminal_page_test.dart`.
Produces: `TerminalPage(inList, shown, zoom, controls)`, public `TerminalPageState` with `insertText(String) -> Future<bool>`, `capture()`, `vpnMended()`, `waitingForServer`; `terminalText(String)`; `kTerminalKeyBarHeight`.

- [ ] Tests: goes on with the PC's last kept shell; none kept starts a new one; a hidden one does not ask for the password and connects once shown; shown again after "Shell exited" connects; notification held only while connected or coming back; reload connects again; the font follows the text size; End keeps the page and offers a new shell.
- [ ] See them fail, implement, see them pass, commit.

### Task 2: the server type and the home screen

Files: `lib/models/server.dart`, `server_match.dart`, `lib/widgets/server_icon.dart`, `server_webview.dart`, `lib/pages/page_profile.dart`, `lib/utils/server_check.dart`, `lib/screens/server_form_sheet.dart`, `home_screen.dart`, `lib/widgets/home_notices.dart`; `test/screens/home_terminal_test.dart` (new), model and form tests.
Produces: `ServerType.terminal`; `importedTerminalServerId(String)`, `terminalMachineId(Server)`, `terminalServer(GpMachine, String adminUrl)` in `goproxy_import.dart`.

- [ ] Tests: opened by a tap in the list and stays connected behind another server; never made ahead; a link to GoProxy's address does not open it; Edit has only the name; the swipe strip lies above the key bar; without GoProxy a notice; another GoProxy address makes a new page; no PC mode; bookmarks do not offer it.
- [ ] Fail, implement, pass, commit.

### Task 3: dictation

Files: `lib/speech/speech_controller.dart`, `terminal_page.dart` (`cvInsert`), `home_screen.dart`; `test/screens/home_terminal_test.dart`, `test/speech/…`.

- [ ] Tests: the text goes in without Enter although "send" is on; line breaks become spaces; a closed terminal offers the text; with AI on it is still typed as it is and there is no AI button; "Dictated" inserts there too.
- [ ] Fail, implement, pass, commit.

### Task 4: choosing the import

Files: `lib/goproxy/goproxy_import.dart`, `lib/goproxy/ui/pc_import_sheet.dart` (new), `goproxy_settings_tab.dart`, `pc_pages.dart`, `goproxy_screen.dart`, `home_screen.dart`; tests of each.
Produces: `PcImportItem`, `PcImportKind`, `pcImportItems(machines, existing)`, `pcProblem(machine)`, `showPcImportSheet(context, machines, items) -> List<PcImportItem>?`, `importPcItems(...)`.

- [ ] Tests: first ticks; reasons; the count; only chosen ones are added; two PCs' terminals stay apart; unticked ones stay; only terminals chosen: no password; "Open" adds one; after a job only what is there is refreshed; cancelled: nothing changes.
- [ ] Fail, implement, pass, commit.

### Task 5: "Show as server"

Files: `terminal_page.dart`, `pc_pages.dart`, `goproxy_screen.dart`, `home_screen.dart`; tests.

- [ ] Tests: adds it once, shows it, goes on in the same shell, and leaving the page does not end an unused shell.
- [ ] Fail, implement, pass, commit.

### Task 6: finish

- [ ] Mutation check, pictures of the sheet, the list and the terminal, `AGENTS.md` and README, all checks, one review by a fresh reader, release APK.
