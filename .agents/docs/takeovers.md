# Takeovers

A takeover is a system behaviour dock2 changes while it runs, and its state outlives dock2: a preference the Dock reads, an entry the window server holds. Each is a `Takeover`, run through `Takeovers`, and each follows the same rule. The person's own state is journaled before anything changes, and nothing changes if the journal can't be written. Every exit has a path that puts that state back, and no path loses it.

| Takeover | Through | When |
| --- | --- | --- |
| The system Dock | `com.apple.dock`: auto-hide on, a reveal delay of 1000.0625 s, `minimize-to-application` off, then a restart | while dock2 runs |
| Spotlight's ⌘space | the window server's table of system hot keys (SkyLight, private), entry 64 | the summon shortcut is ⌘space |
| Show in Finder | the global `NSFileViewer` default, naming dock2's bundle | the person chose it |

- **The system Dock** reads its preferences only as it starts, so a change is followed by SIGTERM, after which launchd relaunches it. The odd delay marks dock2's hiding alone, unlike the 1000 a common tip has people type. Minimised windows stay the hidden Dock's own items, since that's where dock2 reads them; dock2's own setting decides where they show. A value is cleared before it's set, because cfprefsd skips a write that `CFEqual` calls equal, and `95` equals `95.0`.
- **The hot key table** is live and session-wide, writes no preference (System Settings still shows the person's shortcut), and outlives the process that changed it: after a `kill -9`, Spotlight's shortcut stays dead until something switches it back. With the entry off, dock2 registers ⌘space itself.
- **`NSFileViewer`** sends AppKit's reveals and `open -R` to dock2, launching it if needed. It covers revealing, not opening: macOS gives folders to Finder alone. Only the bundle can take it over, since a build run from a terminal is no bundle LaunchServices can send items to. While dock2 holds it, dock2's own "Show in Finder" opens the item's folder in Finder, since a reveal would come back to Files.

## The journal

`~/Library/Application Support/dock2/takeovers.plist` is the only record of the person's state.

- A launch that finds a journal keeps it, since the system by then holds dock2's state, and gives back at once any entry this run won't take over.
- A takeover the journal lacks, whose mark the system shows, is recovered from the system (`recovered()`), so dock2's own state is never journaled as the person's. The marks: the Dock's 1000.0625 delay, `NSFileViewer` naming dock2, and a hot key off in the table while `com.apple.symbolichotkeys` has it on.
- An unreadable journal is set aside as `takeovers-unreadable-<epoch>.plist`, since it may hold what recovery can't know, such as the person's own reveal delay. Entries a newer dock2 wrote, under names this one doesn't know, are kept for that one.
- A give-back is read back. One the system didn't take stays journaled for the guard, `--restore` or the next run. `releaseAll()` gives the system Dock back last, since that restarts it, and the journal goes once it's empty.

## Who owns it

`InstanceLock` is a `flock` on `dock2.lock` beside the journal. Whoever holds it owns the journal: a running dock2, `dock2 --restore`, or the guard while it gives back. A second dock2 waits two seconds for it, then exits.

Before taking anything over, dock2 starts `dock2 --guard <pid>`: the same executable, so always the same build, in its own session so a terminal's Ctrl-C reaches dock2 alone, inheriting no descriptor but stdio and a readiness pipe. It ignores SIGINT, SIGHUP and SIGTERM, waits on a kqueue for dock2's exit (which reports SIGKILL too), then takes the lock without waiting and gives everything back if the journal is still there. If a new dock2 already holds the lock, the journal is that one's and the guard leaves. `GuardKeeper` restarts a guard that dies, at most five times a minute.

| What happens to dock2 | What gives everything back |
| --- | --- |
| Quit, SIGINT, SIGTERM, SIGHUP | dock2, in `applicationWillTerminate` |
| A crash, SIGKILL | the guard |
| dock2 and the guard both killed, power loss | the next launch, which keeps the journal and gives back on quit; or `dock2 --restore` |

The cask's uninstall quits dock2, then runs `dock2 --restore`, and its `zap` removes the journal only after both.

## Limits

- The system Dock can still be brought back from under dock2 by turning its auto-hide off (⌥⌘D, System Settings).
- A Dock recovered without its journal comes back with auto-hide unset: the mark says dock2 hid it, not whether auto-hide was the person's own.
- With auto-hide off, dock2 covers the bottom of windows that reach the screen's edge, since nothing public reserves screen space.
