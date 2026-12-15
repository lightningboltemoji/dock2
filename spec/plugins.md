# Plugins

The interface between dock2 and the plugins it runs, version 1. dock2's side is `PluginProtocol.swift` and `ViewNode.swift` in `Dock2Core`. A plugin's side is any WebAssembly module, and `Plugins/sdk` is the Rust SDK for it. The JSON shapes are those two files' and the SDK's, kept equal by `PluginProtocolTests` and `ViewNodeTests`. This page is what they mean.

A plugin adds what dock2 can't know on its own: a player's state, a vault, a service's API. It never draws. It describes, and dock2 renders, so a plugin looks like dock2 and works from the keyboard without trying.

## The package

A folder `<id>.dock2plugin`: `manifest.json`, the module, and its assets.

- `id` is reverse-DNS and unique. `version` is three numbers, and `api` the interface version it targets.
- `capabilities` is an object keyed by capability, each with what it reaches and a `reason`, a sentence. A capability without a reason, a scope naming what it can't reach, or a folder setting with a default refuses the install: the folder is the person's to pick.
- `commands`: each an id, title, subtitle, icon and keywords, whether it opens a view, and whether it stays hidden until the plugin lists it. The person may bind any of them to a global shortcut. The plugin hears the command, never the key.
- `results`: whether it answers search, the shortest query it wants, its section's title. `tiles`: each an id, a title, and whether it's on the dock by default.
- `settings`: each an id, a title, a kind (`text`, `secure`, `toggle`, `choice`, `number`, `folder`) and a default. A secure setting is kept with the secrets, never in the settings file.
- `icon` and `tint`. An icon is `{"symbol": …, "tint": …}`, `{"png": "<base64>"}`, `{"app": "<bundle id>"}` or `{"file": "<path>"}`, and in the manifest alone `{"image": "<file>.png"}`, a PNG inside the folder. A tint is one of eight system colours: red, orange, yellow, green, blue, purple, pink, gray. A picture is square and edge to edge: corners, margin and shadow are dock2's.

Installed code lives in `~/Library/Application Support/dock2/Plugins/<id>/`, storage in `PluginData/<id>/`, secrets in the Keychain. The person's choices about a plugin are the settings file's `[plugins."<id>"]`, so they follow the file between Macs. Removing a plugin deletes its code, storage and secrets, and keeps its choices.

## The module

It exports `memory`, `dock2_alloc(len) -> ptr`, `dock2_free(ptr, len)` and `dock2_handle(ptr, len) -> u64`. dock2 writes an event's JSON into an allocated buffer and calls `dock2_handle`, which answers with its effects' JSON as `ptr << 32 | len`, or 0 for none. It imports `dock2.log(level, ptr, len)`, `dock2.now_ms()` and `dock2.random(ptr, len)`, and nothing else: no WASI, nothing that reaches out.

## The model

A plugin is an actor. dock2 delivers one event at a time, and the plugin answers with effects. All I/O (network, files, storage, secrets, the clipboard, programs, services) is an effect dock2 performs, and its result comes back as a later event, carrying the request's id. Nothing a plugin calls blocks, and nothing calls into it while it runs. Effects from one answer apply in order, so a read after a write sees it.

| Call | Budget |
| --- | --- |
| interactive: a command, a query, an action, a submit, a filter, a scope, a tile click | 50 ms |
| background: anything else | 1 s |

A call past its budget is interrupted. Memory is capped at 64 MiB. A call that traps, overruns or runs out of memory discards the instance, and the next event starts a fresh one with its storage intact. Five in a minute suspend the plugin until dock2 quits, Settings tries it again, or new code is installed. Its switch stays on: whether it's on is the person's to say.

An instance starts at its first event with `started`, its settings and the capabilities it holds, and hears `granted` and `settings` as they change. With nothing to do (no tile, view, timer, subscription or unanswered request), it unloads after three minutes without an event, hearing `stopped`.

## Surfaces

- **Commands**: listed in search under the plugin's name. `setCommands` says which the plugin's state calls for, such as Sign In while signed out.
- **Results**: rows in the plugin's own section, which arrive when they arrive, at its end.
- **Views**: `showView`, then `updateView` by the view's id, which may change its kind in place. A view brings dock2 up only in answer to something the person did (a command, an action, a form, a tile, or the answer to a request one made, within 10 s), and otherwise shows only while dock2 has the keyboard.
- **Tiles**: an image or icon, a badge, a progress ring and a caption, at the dock's tile size.
- **Toasts**, **copies** (a concealed copy is never kept by clipboard history, and is cleared after 30 s), **timers** (a tenth of a second at the shortest, 32 at most).

A view is a list, a detail, a form or a grid. Actions are per item or per view: the first is ↩, the second ⌘↩, and ⌘K lists them all. A plugin may bind an action to ⌘ or ⌘⇧ with a letter, but never ⌘K, ⌘P, ⌘W, ⌘Q or the text-editing chords. A chord that clashes is not made, and the action stays on ⌘K. A plugin can't choose colours beyond the eight tints, fonts, layout or sizes, and has no canvas: an image is the escape hatch.

## Storage

Always allowed, kept on this Mac: string keys to string values, ordered by their UTF-8 bytes, so a prefix such as `item/` serves as a table. A plugin reads several keys at once; lists a page of a prefix's keys, forward or back, with values or without; and writes a batch of sets, deletes and prefix deletes, all applied or none. An index is the plugin's own keys, written in the batch it indexes. No query language: SQL would put a dialect in the versioned interface and a database's reach in the plugin's hands, and a store with one writer needs atomic batches, not isolation.

| Limit | |
| --- | --- |
| a key | 1 KiB |
| a value | 24 MiB |
| a plugin's storage | 256 MiB, each entry counting its key, its value and 16 bytes |
| a listed page | 1,000 entries or 4 MiB, and never empty |

A batch past a limit is refused whole, with an `error` under its request.

## Capabilities

A plugin reaches nothing outside itself that the person hasn't granted. Installing shows dock2's line for each capability, what it enforces, with the plugin's reason under it, never in its place, and a switch. An update asks again only for what it reaches beyond what was agreed to. The settings file keeps what was revoked, so a revoke survives reinstalling, and revoking ends at once whatever the capability holds open.

| Capability | Grants |
| --- | --- |
| `network` | HTTPS to the hosts it names (`*` for any, or a host from one of its settings, for a self-hosted server); a response whole up to 16 MiB or streamed; up to eight `wss` WebSockets |
| `local-network` | plain HTTP to the `host:port`s it names on this Mac or the local network, and over the Unix sockets it names |
| `query` | what's typed in search, so it can answer with results |
| `clipboard.write` | copying, and marking a copy concealed |
| `paste` | pasting into the app in front, through dock2's Accessibility |
| `secrets` | Keychain items of its own |
| `files` | the folders the person picked for its folder settings: read, or read and write; and watching them |
| `apps` | opening links of the schemes it names, and files in the apps it names, in answer to an action |
| `xpc` | messages to the XPC services it names, each only while signed by the team it names; Apple's are refused |
| `run` | the commands it declares |
| `now-playing` | the system's now-playing information and controls |

`clipboard.read` is reserved: a manifest may declare it, and it grants nothing yet.

- **A command** is a program by its absolute path, and its arguments, each fixed or a slot (`{text}`, `{path}`, `{folder}`) the plugin fills as it runs it. A slot is one argument, never read by a shell, never starting with `-`; a path or folder lies inside a folder the person picked. The manifest, not the code, says what may run. `"args": "*"` is the escape, off until the person switches it on. A program runs disclaimed, answering to macOS for itself rather than with dock2's grants, with a minimal environment, for at most a minute.
- **A service** is reached by its Mach name. dock2 is what connects, so it sets the plugin's id on every message (`dock2.plugin`), and the service can tell which plugin speaks. Values are JSON's own, with `{"$int"}`, `{"$uint"}`, `{"$double"}`, `{"$data"}`, `{"$date"}` and `{"$uuid"}` where JSON can't say which.
- **Always allowed**: its own storage, a view, toasts, timers, and opening a web page or a document in answer to an action. Never an app, a script or an installer, which would run a program.
- **Never**: a program except a command it declares; lending dock2's own access; Apple's XPC services; reading the screen, another app's windows, or another plugin's data or secrets; sending keystrokes or clicks.
