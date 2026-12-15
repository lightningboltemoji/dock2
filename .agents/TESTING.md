# Testing

Validate rather than guess. The real Dock and Spotlight are on this Mac and in every VM, so measure them through Accessibility and screenshots rather than recalling how they look, and check dock2 against them the same way.

## Hard stops

- **Never leave the person's Dock hidden.** Anything that touches `com.apple.dock`, the hot key table or `NSFileViewer` goes through `Takeovers` and the journal. After changing a takeover, test the crash path: `kill -9` dock2 and check the guard gave everything back. `dock2 --restore` (`make restore`) gives back whatever a dead dock2 left.
- **Run dock2 in a Tart VM**, not on this Mac, unless the work needs this Mac's display or GPU. This Mac's Dock is the person's, and they may be using it.
- **Observe through `DOCK2_DEBUG=1` and `dock2 debug …`, not synthetic input.** A key dock2 doesn't take lands in whatever is in front, usually the terminal running the session, and a posted pointer move takes the person's cursor.
- Back up `com.apple.dock` with `defaults export` before dragging anything onto either Dock.

## Automated

| Command | What it runs |
| --- | --- |
| `make build` | the engine and calculator (cargo), the plugins (WebAssembly), the helpers, then `swift build` |
| `make test` | the engine, calculator, plugins and helpers, the icon fixtures (actool, so Xcode), then `swift test` |
| `make example` | rewrites `config.example.toml` from the settings' schema; its golden test fails while it's stale |

CI (`.github/workflows/ci.yml`) runs `make build` and `make test` on every pull request, and `release.yml` runs them before publishing anything.

Logic that can be pure goes in `Dock2Core`, with a test. `Dock2System` is tested against a temporary directory in place of the real one (the journal, the clipboard store, file operations), and the plugin host against `Plugins/test-guest`. Nothing tests the windows: they're checked by hand, against the real system. The cross-volume move runs only when `DOCK2_SECOND_VOLUME` names a folder on another volume, such as a RAM disk.

## Running the build

```sh
make build
.build/debug/dock2 quit                       # quits any running dock2, which gives everything back
DOCK2_DEBUG=1 DOCK2_CONFIG=/tmp/dock2.toml nohup .build/debug/dock2 > /tmp/dock2.log 2>&1 &
.build/debug/dock2 status                     # "debug": true
```

- Quitting a running dock2 is always fine, whoever started it. Don't relaunch the one you replaced afterwards. `kill -TERM` does the same as `quit`. In the shell that started dock2, a bare `wait` waits for dock2 too: wait for another job by its `$!`.
- Give a run its own config, copied from the real file: a file without `onboarded = true` under `[general]` opens the first launch and waits there, with the control socket silent. `lsof -p <pid> | grep toml` says which file a run reads.
- dock2 empties its environment at launch (`LaunchEnvironment`). A variable a temporary build reads through `ProcessInfo` never arrives, so read a scratch file instead.
- `DOCK2_REDUCE_MOTION`, `DOCK2_REDUCE_TRANSPARENCY`, `DOCK2_INCREASE_CONTRAST` (`=1`) and `DOCK2_APPEARANCE=dark|light` stand in for the system's settings. A pixel measurement pins the appearance, since the Mac can turn dark mid-session. `DOCK2_FULL_DISK_ACCESS=off` and `DOCK2_LOCAL_NETWORK=off` act as if refused. `DOCK2_KEY_STORE=file` keeps the clipboard's key out of the Keychain.
- Time main-thread work on a release build (`make release`). The debug build bakes a form's motion about fifteen times slower.
- What a run opens from search is learned in `picks.json` and `usage.json`, in Application Support whatever `DOCK2_CONFIG` says. Copy both before a run that opens results, and put them back once dock2 has quit, since it writes them over the top as it goes.
- The build and the installed `Dock2.app` share `Clipboard/` but not its key, so each sets the other's `index.sealed` aside as `index-unreadable-<epoch>.sealed`. Move it back after quitting the build, or run with `history = false` under `[clipboard]`.
- A debug build has the demo plugin, which has every view kind in every variation over fixed data. `dock2 summon "demo gallery"`, then `dock2 debug key return`. Demo Maximal fills a view past its room, so a layout bug seen in a real plugin's view usually shows there too. A new view kind or variation gets a `Screen` in `Plugins/demo`.
- If the person is at the Mac during a driven run, ask them to keep their hands off: a click elsewhere dismisses dock2, and their typing lands in it.

Recording, reading a take, measuring, and posting input that `dock2 debug` can't: `.agents/docs/observing.md`.

## In the VM

Drive the guest with the `macos-vm-testing` skill (`vmt`). Run `tart list` and use the running VM. If none is running, ask; don't start one. `golden-gate-base` is macOS 27, `tahoe-base` macOS 26.

- Copy a build in with `tar -C .build/debug -cf - dock2 | tart exec -i <vm> /bin/sh -c 'mkdir -p /tmp/d2 && tar -xf - -C /tmp/d2'`. Run from `/tmp/d2`, it looks for the demo plugin in `/tmp/dev-plugins` and the helpers in `/tmp/helpers`. Copy `.build/dev-plugins` and `.build/helpers` there, or no app draws its own icon.
- dock2 holds `tart exec` open however it's started, and the exec ending takes dock2 down, after which the guard gives the Dock back. Keep that exec running in the background on the host for as long as dock2 should run, and poll `status`.
- ⌘space stays with the host. A debugging dock2 in a VM shows a tab on the screen's right edge that summons it, and `tart exec <vm> /tmp/d2/dock2 summon` works from outside.
- `dock2 debug audit` lists what this macOS lacks of the private API dock2 uses, with no dock2 running.
- The display follows the VM's window, so take sizes from `debug state`. The pointer counts as a mouse, which shows what a trackpad hides. The paravirtual GPU's glass is near a real Mac's but not equal to it: fit a look on the Mac, and compare two macOS versions in two VMs.
- These images enforce no code signing, so the hardened runtime refuses nothing there. To see what an entitlement allows, use this Mac and a C program that links `Engine/target/dock2/libdockwasm.a` and is signed as `make app` signs, never dock2 itself.
- The Swift tests run in a guest too. Build with `swift build --build-tests` and copy over Xcode's `Platforms/MacOSX.platform/Developer/{Library/Frameworks,Library/PrivateFrameworks,usr/lib}`, naming them in `DYLD_FRAMEWORK_PATH` and `DYLD_LIBRARY_PATH`. Run each `.xctest` binary through `swiftpm-testing-helper --test-bundle-path <binary> --testing-library swift-testing <binary>`, and only those `.build/debug` lists, since it can hold bundles of removed targets. Tests find their inputs by `#filePath`, so `config.example.toml`, `Plugins/bitwarden/vectors` and `.build/test-plugins` go at this checkout's own path in the guest.
