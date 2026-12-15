# Plugins

`spec/plugins.md` is the contract. This page is how dock2 keeps it.

## The engine

wasmtime behind a C ABI of dock2's own (`Engine/`), with Cranelift compiling a plugin to native code. wasmtime rather than an interpreter, because an interpreter is too slow for a large answer inside an interactive budget, and WasmKit, the pure-Swift one, can't interrupt a call.

- **Code runs from MAP_JIT memory** (`Engine/src/jit.rs`), the one memory `allow-jit` lets become executable under the hardened runtime. A compiled module is copied in by `write_image`, the one function `jit-write-allowlist` lets write there, and loaded with `Module::deserialize_raw`. wasmtime's publish hook refuses code anywhere else, so nothing calls `mprotect`. wasmtime's own loading, which makes its mmap executable, is killed under `allow-jit`, and would need `allow-unsigned-executable-memory`, which lets anything in the process make memory executable.
- The app is signed with both entitlements, ad-hoc as well as with a certificate, so every build runs plugins alike: a certificate brings the hardened runtime, which enforces `allow-jit`, and the allowlist holds under either.
- A 1 ms epoch ticker and a deadline callback that reads the wall clock end a call within a tick of its budget. The ticker waits on a condition while no call runs, so an idle dock2 wakes about twice in five seconds.
- The engine is built with `panic = "abort"`: a panic in a call poisons its instance, and the host starts a fresh one.
- A compiled module is cached by the module's hash and the engine's version (`PluginCache/`), since compiling takes 26 ms and reading back 1.

## The host

Each `PluginInstance` runs on a queue of its own. `PluginHost` checks every effect against the manifest and the person's grants, in a switch with no `default`, so a new effect can't skip its check. The guards on a path, a command's arguments and a host (`PathGuard`, `CommandGuard`, `HostPort`) are pure, in `Dock2Core`, where they're unit-tested.

- What a plugin keeps open (a timer, a subscription, a request it waits on, a socket, a process, a watch) is held under the capability that allowed it (`PluginResources`). Revoking ends it at once, and an answer is delivered only while its request is held.
- **Choices** are the settings file's (`PluginChoices`). A key not written there is what the manifest says: a first-party plugin starts off, and one installed from a folder or a development build starts on, since installing it was the person's choice. Grants are kept as what was revoked, so an update, a rebuild or another Mac keeps a revoke. What was last agreed to (`PluginData/<id>/agreed.json`) is this Mac's, and an update's sheet asks only beyond it. Removing a plugin leaves its table in the file, since taking it out would reset a copy still installed on another Mac.
- **Network**: each plugin has an ephemeral `URLSession` of its own, so no cookie, cache or credential crosses between plugins. A redirect is followed only within the manifest's hosts (`RedirectGuard`). Plain HTTP and HTTP over a Unix socket go through dock2's own client (`LocalHTTP` over Network.framework, parsed by `HTTPResponseParser`), since `URLSession` has no Unix sockets.
- **Files** are resolved by `PathGuard` on a queue of the host's own, since a folder macOS guards may prompt and wait. A write replaces the file through one renamed over it, its last step opened `O_NOFOLLOW` so a swapped-in link is never written through, and `O_NONBLOCK` so a FIFO is refused rather than waited on.
- **Commands** (`PluginProcess`) are `posix_spawn`, never a shell, disclaimed (`Disclaim`), with `POSIX_SPAWN_CLOEXEC_DEFAULT`, in a process group of their own, with `PATH`, `HOME`, `LANG` and `TMPDIR` alone. A program is checked against its manifest `team` with `SecStaticCode` before each spawn. Stopping sends the group SIGTERM, then SIGKILL two seconds on.
- **Services** (`PluginXPC`) are held to `anchor apple generic and certificate leaf[subject.OU] = "<team>"` with `xpc_connection_set_peer_code_signing_requirement`, since any LaunchAgent can claim a name in the person's domain.
- **Storage** (`PluginStorage`) is SQLite through the system's `SQLite3`, one `WITHOUT ROWID` table of keys to values kept as bytes. Keys order by their UTF-8 bytes (`BINARY`), so a prefix is a range of the index: from the prefix to the prefix with its last scalar stepped up one, stepping over the surrogates. Each write is one `BEGIN IMMEDIATE` transaction, in WAL with `synchronous = NORMAL`, so a failed write or a process killed mid-batch leaves the store as it was. Reads answer as a list, since a dictionary would take "é" and "e\u{301}" for one key.
- **Secrets** are Keychain items under dock2's bundle identifier and `.plugin.<id>` inside the bundle and a 0600 file outside it, on a queue of their own, since the Keychain may block on a prompt. Secure settings are secrets under a `dock2.setting.` prefix the plugin's own secret effects can't touch.
- **`derive`** runs PBKDF2-SHA256 or Argon2id natively in the engine's crate, off the main thread: 600,000 rounds take 0.3 s in a plugin, and Argon2id's 64 MiB is a plugin's whole memory.
- **Opening** a URL or a file happens only in answer to the person, never to typing, and a file only if it's content by allowlist. An app that runs what it opens (Terminal's Shell role, a launcher for jars) is refused, read from its own `CFBundleDocumentTypes` beside a list by name (`Apps.runners`).

## In dock2

`PluginsController` puts a plugin's commands in Commands (those it last listed, kept in `PluginData/<id>/commands.json` so Commands is right before it runs), its results in their own section, its views on the panel's stack, and its tiles after a separator. Installing from a folder, or switching a first-party plugin on for the first time here, shows `PluginAsk`. `dock2 plugin list | install | dev | remove` does the same from a terminal and tells a running dock2 by a distributed notification. `dev` installs again whenever the module or manifest is rewritten and has settled, and streams the plugin's log.

Development plugins are what `make plugins` builds into `.build/dev-plugins` (the demo), loaded only under `DOCK2_DEBUG=1` and never from the bundle.

## First-party

- **Now Playing**: MediaRemote answers its reads only to entitled processes and platform binaries, so a small library that `/usr/bin/perl` loads (`Helpers/now-playing`) streams the state as JSON lines, artwork only when it changes, and exits when dock2 closes its stdin. Commands (play, pause, next, seek) need no entitlement, and dock2 sends them itself.
- **Bitwarden**: prelogin, the master key derived by dock2, the password grant with any second factor, then sync. The account's user key is opened with the stretched master key, organisations' keys with the account's RSA key, and each item with its own key: AES-256-CBC under HMAC-SHA256. The vault opens a slice per event, three hundred items each with a timer between, so no vault outruns the budget. The master password and key are dropped once used. Only a refused refresh token signs out: offline, the session and the last sync stay. Every copy is concealed. Its crypto is tested against vectors sealed with real keys (`Plugins/bitwarden/vectors`), not against Bitwarden's servers.
