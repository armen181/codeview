# A PC's terminal as a server, and choosing what to import from GoProxy

Approved by the owner on 2026-12-24.

## Why

- The import takes every PC it can; "Open" on one PC adds all the others too.
  The owner wants to pick what becomes a server.
- A terminal opens only from GoProxy > PCs, as a page on top of everything. The
  owner wants it in the server list, next to opencode and DSH.

## 1. Choosing what to import

A sheet lists GoProxy's Remote PCs, each with what it offers: opencode, DSH,
Terminal. Nothing is added before the button is tapped.

- Ticked at first: everything that can be imported, except terminals codeview
  does not have yet. What codeview already has says "already in codeview".
- A tick on something codeview has refreshes its address and password. Without
  a tick it stays as it is: importing never deletes a server.
- A PC that is offline, never checked, or whose host key is not confirmed says
  so and has no ticks. A web UI that cannot be opened says why.
- The button says how many: "Import 3".
- The admin password is asked after the choice, and only when something chosen
  needs GoProxy's web login (opencode's password, a DSH through GoProxy).
- The same sheet for: GoProxy > PCs, Settings > GoProxy, and the first connect.
- "Open" and "Open DSH" on a PC add only that one. A finished DSH or web UI
  action refreshes only what codeview already has of that PC.

## 2. A terminal as a server

- `ServerType.terminal`, id `goproxy-terminal-<pcId>`, name `<PC> · Terminal`,
  address = GoProxy's. One per PC. No secret is stored.
- It has its own icon, can be swiped to, moved, renamed and deleted. Edit asks
  only for the name.
- It is created when it is opened first, never ahead of time: GoProxy allows 8
  shells. It stays connected while other servers are shown.
- It goes on with the PC's kept shell (GoProxy keeps one for 24 hours), else a
  new one starts. Coming back to a terminal that closed connects it again.
- Only the shown terminal may ask for the admin password.
- The notification that keeps codeview running is there while it is connected
  or on its way back, not while it is closed.
- The menu's reload connects again, the text size changes the font. PC mode is
  off.
- "Show as server" on the terminal page makes it a server and goes on in the
  same shell.
- Dictation types into the terminal and never presses Enter: line breaks become
  spaces, "Send by itself" does not count here. No AI editing: there is no
  message box to edit.
- Without GoProxy, the entry says so and leads to its settings.

## Not part of it

GoProxy itself does not change. No second terminal per PC in the list (the
PC's page still opens more). No terminals without GoProxy.

## Approaches

1. **codeview's own terminal page in the list (chosen).** It has the keys the
   phone keyboard lacks, the login codeview already has, and comes back after a
   lost connection.
2. GoProxy's web page with its terminal in a normal server page: needs a second
   login, has no such keys, and codeview may not add any to a page.
3. A shortcut in the list that opens today's page on top: cannot be swiped to,
   and closes when it is left.
