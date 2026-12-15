# The dock

The dock is the system Dock redrawn: its platter (the glass slab), tiles, labels (the name over a hovered tile), running dots, badges and bounce, measured off the real one and pinned by `DockMetricsTests`. dock2's own additions (the ring, the echo, tile numbers, the puck, plugin tiles) are drawn in the Dock's language.

## Geometry

Everything derives from the tile size, 16 to 256 pt, which the first launch copies from `com.apple.dock tilesize`. The Dock's own range ends at 128, and its formulas stop holding past it (its corners stay 28 on a platter twice the height), so past 128 the dock is the Dock at 128 magnified. The label stays 14 pt at every size, as the Dock's does. The Snow Leopard style is Mac OS X 10.6's Dock at tile size 56, measured from one screenshot and grown in proportion. Its label and badges are the glass's, since no screenshot shows them.

The system Dock shrinks its tiles once its end tiles' slots come closer to the screen's edges than a slot less 6 pt. dock2 keeps the platter's left end and the puck's right end that far in. When they don't fit, the puck's cells go finer, then the dock slides left of centre, then the tiles shrink (`DockLayout.fit`). That rule was measured on one screen at tile sizes 96 to 128, and held to a hundredth of a point from 12 tiles to 39.

## Tiles

`DockModel.compose` orders them: the Files tile, the pinned apps, the running apps that aren't pinned in launch order (no separator between, as on the Dock), a separator and plugin tiles, a separator and minimised windows in the order they were minimised.

- An app is pinned, sidelined or neither. `DockChoices` moves it between the lists, writing both keys through `SettingsStore.dockChoices`.
- **Finder** runs whenever the desktop does, so it counts as running only while `AppWindows` holds a window of its: the desktop is no `AXWindow`. Without Accessibility, Finder never counts.
- **A link to an app** (a symlink or alias, as apps that keep versions in a folder leave in Applications) is pinned by its path. `AppDirectory` gives it the bundle identifier of what it leads to, so past the settings it equals the running app. Where it opens from is looked up at the click, since the link may have moved on.
- `AppDirectory` resolves an app once: the copy that runs, else the one the person's link leads to, else LaunchServices' choice. It forgets one the catalog finds moved, rebuilt or re-iconed, reading `Info.plist` from disk since `Bundle` caches the first it read. Its name is what the app calls itself (`CFBundleDisplayName`), as the menu bar shows it, where the system Dock shows the file's name.
- Icons are rendered at the tile's size, since an `NSWorkspace` icon reports 32 pt and would be stretched, and lie on whole device pixels.
- An app hops until `isFinishedLaunching`, read a turn after `didLaunchApplicationNotification`, since finishing changes nothing in `runningApplications`. No `NSRunningApplication` is observed by KVO: one freed while observed takes dock2 down.
- A click opens the app with `NSWorkspace.openApplication`. Whatever dock2 opens starts in the session's environment, as from the Dock, because LaunchServices gives a launched app its caller's environment over launchd's. So dock2 empties its own at launch (`LaunchEnvironment`) and reads its `DOCK2_*` switches from what it set aside.
- Menus set `allowsContextMenuPlugIns` off, or a right-click's menu opens with the system's Ask Siri above dock2's items.
- A drag carries only dock2's own tile type, so nothing else takes it. One ended away from the dock unpins, judged by where it ended, since a drag one Esc cancels reports no operation either. A pinned app that isn't installed stays pinned, out of sight.

## Motion

`DockView.show` diffs tiles by identity. Every move is an explicit animation from where the layer shows now: implicit ones skip a layer added in the same transaction, jump when another is in flight, and can't spring. Layers move by bounds and position, never `frame`, since a growing tile carries a scale. A tile changing size takes its new bounds at once and shows the change as a scale, so its badge and shade scale with it. Text layers have no `contents` action, or a redraw in the commit that moves them would cross-fade.

The reveal, the hide, the reshape and the launch hop are the system Dock's, measured (`DockMotion`). The tiles' entrance, the sideline's springs and the tile numbers are dock2's own, tuned by eye against recordings. Springs reach Core Animation as mass, stiffness and damping (`CASpringAnimation(_:)`), so a hop's keyframe track and the move under it agree.

## The sideline

Apps that have to run without being wanted (Zoom waiting for calls) can be sidelined onto a puck of glass right of the platter, while they run. The dock keeps only the apps that were chosen, and stays centred.

- The puck stands on the platter's baseline, hugs its cells and is never taller than the platter. Its cells are the tile's slot cut into halves, thirds and so on, never under 24 pt. Two cuts are in play, the coarsest that holds every app in one tile's square and the next finer, so icons never shrink far to fill a rectangle. Then the fewest empty cells win, then bigger cells, then more rows (`SidelinePacking`).
- What grows moves on springs a little past its place. What shrinks is critically damped, so the puck never passes its size as it draws back into the platter. A tile crossing between the row and the puck hops over the others.
- The shelf has no puck: there, sidelined apps stand among the running apps.

## Badges and minimised windows

Both are the hidden system Dock's, read through Accessibility (`SystemDockItems`), so without it neither shows.

- **Badges** are each application item's `AXStatusLabel`. An app tells only the Dock, and neither the Dock nor LaunchServices posts anything when one changes, so dock2 reads them as the dock starts to show and four times a second while it's on screen. A badge is drawn to the Dock's measurements, but never under 16 pt across, where the Dock's goes down to 6.
- **Minimised windows** are `AXMinimizedWindowDockItem`s, one per window (a group of tabs is one), which the Dock lists as the genie ends. An item has only its window's title, so `MinimisedWindowMatch` matches each, in the Dock's order, to the window of that title that `AppWindows` heard minimised first within two seconds. Two apps' windows of one title minimised within about 50 ms of each other can swap.
- `AppWindows` runs an `AXObserver` per app on a thread of its own, so a hung app holds up only that thread. `kAXWindows` lists only this Space's windows and a group's tab on show, so a window it omits is gone only once its element answers `kAXErrorInvalidUIElement`. A window minimised that wasn't on show is a group's hidden tab, which the match never takes.
- A minimised window's picture is SkyLight's capture (`WindowCapture`), since ScreenCaptureKit refuses a minimised window and `CGWindowListCreateImage` returns none. It's taken once, when matched, which is as the genie ends, so its buttons show grey where the Dock's, taken as the genie starts, don't. It needs Screen Recording: without it the tile is a blank window in the window's shape.
- A click presses the Dock's own item, so the genie comes out of the hidden Dock, where dock2 can't reach it.
- A Dock restart clears every badge and brings every minimised window back, and dock2's launch and quit both restart it. AppKit never sends a badge equal to the last.

To test them, build a small `.app` in the scratchpad that sets `NSApp.dockTile.badgeLabel` and minimises windows on distributed notifications. Give it a Window menu, or the Dock's menu lists none of its windows, and `minSize` and `maxSize` equal to its shape, or this Mac's tiling window manager reshapes it. A bare executable that becomes a regular app isn't heard by `RunningApps`, and loses its Dock tile when the Dock restarts. Test Minimize All on Terminal, since a test app restores some of its own windows after it. Badge and minimise after dock2 is up, since its launch restarts the Dock.

## Auto-hide

`AutoHide` is a pure reducer, run by `AutoHideDriver`, measured off the system Dock: the pointer on the screen's bottom row reveals the dock, and it slides away once the pointer rises above the platter. The delays allow for dock2's own latency and run on dispatch timers, since `asyncAfter`'s leeway showed. A display arranged below takes the pointer past the edge rather than holding it there. A menu, a drag or dock2 having the keyboard holds the dock up. Slid away, the glass clears to alpha 0, so nothing at the screen's edge is dock2's.

## Accessibility

The dock is what VoiceOver finds in the system Dock: a list named "Dock" of `AXDockItem`s, each with its name, "running" when it is, and Press and Show Menu. The puck's items are a group of their own, "Sideline", after it.

## Limits

The bottom of the main display only, and no magnification. No Trash, folders or stacks, and no app's progress: the hidden Dock's `AXProgressValue` is unread. Windows on another Space when dock2 starts are missing from their app's menu until they change.
