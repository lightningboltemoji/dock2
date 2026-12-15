# Control and observing

## The socket

`dock2 <verb>` is one binary's two ends. The running dock2 serves a Unix socket (`ControlServer`) at `ControlWire.socketPath`: `DOCK2_SOCKET`, else `$TMPDIR/dock2.sock`, else `/tmp/dock2-<user>.sock`, bound `0600`. It takes over a stale socket of the person's that nobody answers at, and refuses anything else at the path without touching it.

- Each connection carries one line of JSON, the version first so another build is named rather than misread, and gets one line back.
- Sockets live on a queue of their own, and a connection silent for 5 s is dropped. Only `ControlRouter.reply` runs on the main thread, so a stuck peer never reaches it. Connections are kept by a count, since a descriptor is reused as soon as it closes.
- The verbs anyone can use (`summon [query]`, `dismiss`, `files [folder]`, `clipboard`, `quit`, `status`) do what the keys and tiles do and no more: none opens a result or reads what's shown. `summon` never dismisses. `quit` returns once dock2 and its guard have let the instance lock go, so a dock2 started next claims it at once.
- The CLI exits 0 when done, 1 when refused, 2 for something that isn't a command, and 69 when no dock2 is listening.

## dock2 debug

A dock2 answers `dock2 debug …` only if it was launched with `DOCK2_DEBUG=1`, the switch that also loads the development plugins. `audit` asks no dock2 at all, so it runs where dock2 won't.

- `state` is JSON: the phase, who has the keyboard, the field's text and form, the rows and the selection, the tiles (name, kind, badge, frame, how a minimised window is drawn, whether it's on the puck), and the frames of the field, the panel's body, its reach, the platter and the puck. Frames are screen points from the main display's top left, which is what `screencapture -R` and a posted event take. A part not showing has no frame: its key is absent, not null. Polled, it answers in about 10 ms, fine enough to time a badge.
- Results arrive over time. Poll `state` until what you need is there rather than sleeping a guess.
- `type`, `key` and `hold` post key events into dock2's own queue, so they take the path a key press does and can't reach the terminal. `type` and `key` need dock2 to have the keyboard, and return before the key lands, so a command sent straight after can overtake it: Esc then `dock2 files` can arrive the other way round. To land one in a window, poll `state` for the first to take effect.
- `hold cmd` stands in for ⌘ held alone; held before `summon`, it's ⌘space kept down. `reveal on` holds the dock up without taking the keyboard.
- `move`, `click` and `drag` post to the HID stream at a target resolved in `state`, a move every 8 ms, since dock2 reads the real cursor and AppKit's drag sessions follow the hardware. They move the real pointer, so use them in a VM. A target is `tile:<name>`, `tile:<n>`, `row:<n>` (from the field up), `field`, `platter`, `edge`, `away` or `x,y`. One `state` says isn't showing is refused, but an `x,y` isn't checked.
- `capture <region>` writes a PNG, and `record <region> <seconds> <file>` a 120 fps movie. The regions are `field`, `panel`, `reach`, `dock` and `display`. `panel` frames the glass where it's going, not where it is mid-growth, so film a growth in `reach`. `screencapture` needs Screen Recording for the terminal.

## Recording

- A ScreenCaptureKit stream, `record`'s included, redraws only the parts of a frame that changed, and the glass in a redrawn part comes out darker: a band around the caret in every frame after the first, and in no still. Frames can also tear. Footage meant to be seen is `SCScreenshotManager.captureSampleBuffer` calls on a fixed clock into an `AVAssetWriter`. A 1040 × 750 region at 2× holds 25 fps that way.
- The glass shows whatever sits behind the reach, shadows included, so hide other apps for a take, listing windows with `CGWindowListCopyWindowInfo` until none are left. To have only the glass change, put a borderless window of your own at `.floating` behind it, ignoring the mouse. Film a reported glitch over the real desktop too: some show only there.
- Footage that leaves the Mac comes from a run whose `[search]` has `sources-off = ["Files", "Clipboard", "Bitwarden"]`, since a letter or two lists files and clips by name.
- No screen-capture method a screen-sharing app uses (`SCStream`, `CGDisplayStream`, `CGWindowListCreateImageFromArray`, `screencapture -v`) changes the platter's glass, in a VM or on a Mac.
- Settings is an ordinary window, outside the regions: find its id with `CGWindowListCopyWindowInfo` (owner `dock2`) and capture it with `screencapture -o -x -l<id>`. Crop with `ffmpeg`, since `sips -c` keeps the middle whatever `--cropOffset` says.

## Reading a take

- Read it as contact sheets: `ffmpeg -vf "fps=3,scale=400:-1,tile=6x5"` for the whole take, then a crop of the moment at full rate. This `ffmpeg` has no `drawtext`, so lay frames out in order at a known rate. A crop's height must be even.
- For timing to the frame, keep the recording's own timestamps (`ffprobe -show_entries frame=pts_time`) rather than resampling, since a frame is written only when something changes, and read one row of pixels per frame for an edge.
- An entrance or dismissal reads as a curve: each frame's mean difference from the take's first. A fade climbs steadily, and a frame that jumps ahead or holds still is a state the window server showed on its own.
- A flash or jerk of a frame or two hides in a sheet. Score each frame by its mean difference from its two neighbours' average: over a flat backdrop at rest, a score past three times the median is worth a look.
- Judge a mark on the platter over a backdrop with some contrast, since over a flat one the band the glass refracts along its foot doesn't show.
- Two captures in a VM can be diffed, since its wallpaper holds still. Take the same build twice first, for the noise floor.

## Synthetic input

When `dock2 debug` can't reach something (a global hot key, a system menu, the wheel), post events from a small `swiftc` tool, in a VM.

- `CGEvent.postToPid` reaches dock2 alone. Each key needs its characters set (`keyboardSetUnicodeString`; Esc `0x1b`, delete `0x7f`), or it never reaches the field. A ⌃-chord goes to the HID tap instead, with no characters set.
- Posted to the HID tap, a key goes to whatever has the keyboard. Read `state` first, and send one Esc per dock2 layer that's up, never a spare: it lands in the terminal.
- A global shortcut is a Carbon hot key, which `debug key` never reaches. Post the chord to the HID tap with its flags, ⌘space first as the control. A function key also needs `maskSecondaryFn`. Give the run a chord nothing else uses, in its own config.
- The wheel: `debug move` over the list, then `CGEvent(scrollWheelEvent2Source:…)` posted to `.cghidEventTap`. A trackpad's sideways gesture is `.pixel` units, `scrollWheelEventIsContinuous` 1, and the phases 128, 1, then 2 for each delta, and 4 with none.
- A window of your own may not land where asked, since a tiling window manager moves it. Read its bounds before clicking at it.
- To see where a click lands, put a plain window under it with a local monitor and post the click: if the window hears nothing and dock2 stays up, dock2 caught it. Try it with no dock2 first.
- The system Dock doesn't reveal for synthetic moves on macOS 27. Measure it through Accessibility (each `AXDockItem`'s title, `AXURL`, `AXIsApplicationRunning` and frame). To photograph it, `defaults export` `com.apple.dock`, turn its auto-hide off and back on, and diff the domain against the export, since `defaults write -int` over a real leaves an integer behind. Its window alone is `SLSHWCaptureWindowList`'s to capture.

## Spotlight

The panel's reference. dock2 holds ⌘space, but `open "spotlight://apps"` raises Spotlight's Apps view (a bare `spotlight://` opens the Siri app's window instead), in the `Siri AI` process, a window of owner "Siri" at layer 23. Post keys to it with `CGEvent.postToPid`; Esc from Apps leaves the plain field. `screencapture -o -x -l<window>` has no shadow or backdrop, so its alpha is the outline. It closes Esc by Esc and leaves `Siri AI` frontmost.

Fit a corner by tracing where the edge crosses halfway between inside and outside, then finding the continuous radius nearest it. Take a shape's box from a row and a column of pixels, not a search out from a seed, which a soft edge stops short.

## Trying a look first

A visual question the app can't answer cheaply, such as five recipes side by side, goes to a harness in the scratchpad: a small AppKit app compiled with `swiftc` from copies of `GlassLayer` and `GlassRecipe`, in a transparent borderless panel at `.floating` that ignores the mouse, driven by a display link. A sweep that rewrites a source file restores on a trap, refuses a dirty baseline, and starts from the baseline's own values: if that first run differs from the baseline, or every run comes out alike, it isn't measuring what it says. Never restore in two steps (a `git checkout`, then a patch put back): killed between them, the tree loses the work. Copy files aside, or `git stash create`.
