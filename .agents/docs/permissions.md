# Permissions

The dock, auto-hide, search, every global shortcut, Files outside the protected folders, clipboard history and plugins need no permission. Every other feature asks when it's first offered or used, and works in a lesser way without.

| Permission | For | Asked | Without it |
| --- | --- | --- | --- |
| Full Disk Access | Files and file search everywhere | the first time Files opens, or the first launch; there's no prompt, only the switch in System Settings | the three folders below, or locks |
| Desktop, Documents, Downloads | the fallback, when the person picks it | macOS prompts once for each | those folders show locked |
| Accessibility | pasting (clipboard history, plugins); badges and minimised windows, read off the hidden Dock; Finder's tile while it has a window | at the first paste, or from Settings; the dock never asks | ↩ copies; no badges or minimised windows |
| Screen Recording | minimised windows' pictures | the first minimised window matched in a run | a blank window in the window's shape |
| Paste from Other Apps | reading the pasteboard, when the person set dock2 to ask or deny | from Settings | clipboard history pauses |
| Local Network | Network and servers in Files; plugins' `local-network` | the first time Files shows anything remote; macOS prompts | Files says so where a server would be |

Input Monitoring is never needed: dock2 has the keyboard whenever it needs keys.

- `PromptedPermission` tells a permission never asked from one refused, through TCC's preflight (private, degrading to asking). Only a prompt lists dock2 in a pane, so Settings → Permissions offers Request Access… while macOS would still prompt: Accessibility's until allowed, the others' once.
- Full Disk Access is probed by whether `~/Library/Safari` is readable, which fails silently without it, at most once a second. dock2 is listed in its pane from its first refused look. Once System Settings is opened from dock2, it checks every two seconds for ten minutes and says when the grant lands.
- Local Network isn't TCC. Its state is what a connection's path finds (`LocalNetwork`), never a Bonjour browse, which is answered either way. Its pane has no anchor (`Privacy_LocalNetwork` and five other spellings land on Privacy & Security), so its buttons open Privacy & Security and the text names the row.
- Run from a terminal, dock2 is the terminal to TCC: its checks, its requests and Settings → Permissions show the terminal's grants. A prompt is seen only from an app opened through LaunchServices. A debug build therefore never raises Local Network's prompt.

## Observing it

- Whether dock2 asked or only checked is in tccd's log: `/usr/bin/log show --last 1h --style compact --predicate 'process == "tccd"'` (zsh's `log` builtin shadows the tool), filtered to `msgID=<pid>.`. Each request's `AUTHREQ_CTX` says `preflight=yes` for a check and `no` for an ask, which alone can prompt.
- The system TCC database is readable: `sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db"` with `client` set to dock2's bundle identifier gives each row's `auth_value` (0 off, 2 on), and `csreq -r <file> -t` decodes its requirement. A row for an ad-hoc build applies to that build alone; one for a build signed with the `dock2` certificate applies to every such build.
- macOS shows one prompt at a time. An unanswered one holds the next back, and an Accessibility prompt outlives the process that raised it. Screenshot before asking, answer whatever is up first, and clean up only once nothing is waiting.
- To measure a request without spending dock2's own answers, use a probe: a small `.app` with its own bundle id, started with `open -n`. `tccutil reset All <id>` cleans up, but finds the bundle through LaunchServices, which skips `/private/tmp`: copy the probe to `~/Applications` and `lsregister -f` it first.
- Local Network's rules are in the world-readable `/Library/Preferences/com.apple.networkextension.plist`, a keyed archive: each `NEPathRule` by `SigningIdentifier`, `MulticastPreferenceSet` false until the prompt is answered, `DenyMulticast` the answer. A VM enforces it and prompts for an app bundle, while a bare binary is refused there without a prompt. Drive System Settings in the guest with a `CGEvent` tool through `tart exec`, since the app has no Accessibility there.
