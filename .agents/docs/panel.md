# The panel and the keyboard

## Who has the keyboard

`Interaction` is a pure reducer over one question, who has the keyboard: resting, revealed or engaged. `InteractionController` runs it. The field is on screen exactly when dock2 has the keyboard, so seeing it means typing goes to dock2.

- **Taking it** makes the stage key with the field first responder. dock2 never comes forward: the app in front keeps the menu bar, and its window resigns key meanwhile, as under Spotlight. **Giving it back** is `NSApp.deactivate()`, which returns key status to that app.
- **The pointer** on the dock starts a 150 ms dwell. The dwell takes the keyboard unless a key went down anywhere in the last 0.5 s (`CGEventSource.secondsSinceLastEventType`, no permission), so a pointer drifting to the edge mid-sentence can't take the typing. A refused or spent dwell waits for the pointer to come back. Summoning (the shortcut, a click on the platter, Show in Finder) is a request, so it's unguarded.
- **Dismissal**: Esc on an empty field, ⌘W, a click elsewhere, another app activating, an app opened from the dock. The activation of the app that was in front when the keyboard was taken isn't one (`frontWhenTaken`), as when Files comes back after macOS's sign-in window closes.
- **Settings**, opened from the panel, goes through `handOver`, which dismisses without deactivating and comes forward with `activate(ignoringOtherApps:)`. Cooperative activation refuses a plain `activate()` from a non-activating panel.
- ⌘Q is swallowed: the app in front still looks focused, and a ⌘Q meant for it mustn't quit the dock.
- dock2 sees keys only while it has the keyboard. There's no event tap, so no Input Monitoring.

## The field and what grows from it

The panel's starting numbers come from Spotlight's on macOS 27, the nearest surface macOS draws: its field, and its growth from 57 to 467 pt in about 235 ms and back in about 210. Everything on the panel stands on one grid (`PanelMetrics`, pinned by `PanelGridTests`), so the field, search's rows, a view and Files line up however they change.

Grown, the panel is **glass on solid**. A ground of the window's own material fills its shape, and a pane of glass (`GlassRecipe.pane`) lies on it over what grew. The field's strip of the ground stays bare. Content that grows from the field is read, over desktops that move and change, so it stands on something still, and the glass laid on it is what makes it dock2's. The pane has nothing behind it to blur, so it reads by its edge. In the light appearance the ground is shaded 13% below white, so a selection, let down through the pane to the ground (`GroundInset`), has somewhere to go.

- The ground fades in on a spring of its own, not on the body's growth, which crosses its first few points in a frame. So a panel grown by eight rows crossfades as gently as one grown by one.
- Fades are done by masks. An alpha set and animated in one transaction animates from the value it replaced.
- Results grow the panel on springs of dock2's own, edge by edge (`GrowthMotion`). An edge moving out goes a little past and back; one moving in is critically damped, so the panel never dips into the field. A change mid-flight carries on at the speed the panel has.
- A screen (a view, Files) lies in a container masked to the glass's shape as it moves, and rides it from the first frame (`ScreenRide`), so it never waits for the glass.
- A screen with a `minimumSize` is resized by the glass's corners (`CornerGrip`). The panel stays centred over the dock with its foot on the field, so a top corner moves it both ways and a bottom one only across. The glass, the bar and the screen follow the corner at once, with no spring. A size the display has no room for is shown fitted to it, and kept for a display that has.

## The field's forms

While empty, the field takes a form: Drop, Gem, Lava lamp, or the plain capsule, which is also what Reduce Motion, Reduce Transparency, Increase Contrast and a Mac without `GlassLayer` get.

- `FieldMotion` (in `Dock2Core`) simulates a form, every shape on springs of its own, as a deformation riding the panel's own motion, so the pour and the growth run at once.
- At each change (a letter, emptying, the entrance, a dismissal) `FormDriver` takes the motion as it stands, applies the change, samples it until it settles, and plays the samples as keyframes on everything that moves: the glass and its lens, the shadow, the clip, the rows' mask, the gem's faces, what rides a screen, the magnifier and the text. The main thread spends a few milliseconds a change and never drives a frame.
- A form draws only unturned rounded rects, placed by where its springs are and never by how fast they go, so the keyframes' straight-line in-between of two samples is the form's own.
- Every slow motion at rest is a whole number of cycles in the rest's period, so a rest loops. Its loop is sampled once for each form and field, phased to the media time.

## Keys

The field's `doCommandBy` gets the text system's commands after any input method. With nothing typed, ← → walk the ring along the tiles and on into the puck. The stage's `performKeyEquivalent` takes ⌘1–9, ⌘W, ⌘, and ⌘K.

**The ring** is the system Dock's keyboard focus on macOS 27 (⌃F3): the icon darkened to 48%, as a press darkens it, and its label.

**The tile numbers** are a condition, not a sequence: ⌘ alone is down, dock2 has the keyboard, no menu is up, and no block is on. Each of those changing looks again. ⌘ can go down before dock2 has the keyboard, as in ⌘space, and sends it no event, so `InteractionController` reads `NSEvent.modifierFlags`, which needs no permission. Taking the keyboard and any key start a 0.3 s block, so a quick ⌘space or a chord shows nothing. A key is heard in both `performKeyEquivalent` and `sendEvent`, since a chord dock2 handles never reaches the second. `NSMenu`'s tracking notifications rule the numbers out while a menu has the keys.

## Global shortcuts

`HotKeys` registers chords with Carbon (`RegisterEventHotKey`, no permission), and `GlobalShortcuts` owns every registration: the summon shortcut, Clipboard History's, Files', and each plugin command the person bound while its plugin runs. Carbon refuses a process's second registration of a chord, yet registers one another process holds and the system's own (⌘⇥, ⇧⌘3). So dock2 settles its own clashes first (`ShortcutAction.resolve`): the summon shortcut, then Clipboard History's, then Files', then the plugins in install order. The rest are reported as taken.

With the summon shortcut at ⌘space, Spotlight's hot key entry is a takeover, engaged before ⌘space is registered. A global shortcut takes its chord from every app, so it's never one that types: `ShortcutRecorder` takes chords with ⌘ or ⌃, or a function key. ⌥ with a digit types `[ ] | { }` on many layouts, and ⌥ with a letter starts an accent.

## Accessibility

Search's results are a list of rows saying their title, subtitle and state, section titles as headings. VoiceOver stays in the field, a search field by subrole, while the arrows move the selection or walk the ring, so the row selected or the tile ringed is announced. Toasts, notices and confirmations are announced as they're put.
