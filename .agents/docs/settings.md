# Settings

## The file

dock2's settings are a TOML file, `~/.config/dock2/config.toml` (`DOCK2_CONFIG` names another), which a person may keep in a dotfiles repo, through a link, and share between Macs. `XDG_CONFIG_HOME` isn't consulted: an app opened at login never sees a shell's environment.

- Every setting is a typed `SettingKey` in `Settings`: its default, the key or keys it's written under, and a codec. `Settings.all` is the table the reader walks, `dock2 config explain` prints, and `config.example.toml` is generated from (pinned by a golden test, rewritten by `make example`).
- A key is written only while it differs from its default, so setting one back takes its line out.
- `Dock2TOML` is emira's TOML 1.0 reader and writer, copied. A document holds the text beside its parse, and `TOMLDocument` splices one value over the text it occupies, or adds one line at the end of its table, so comments, order and spelling survive every write. Keys are paths of segments, since a plugin's id has dots.
- What describes one Mac never reaches the file: the file-access choice and whether macOS was asked about pasting, since macOS keeps those answers per Mac, and Files' size, dragged to fit one display. They live in `state.json` (`SettingKey(machine:)`), behind the same subscript.

`SettingsStore` reads the file and watches it: the file, its folder, and through a link the file it leads to. A change applies in memory at once and is written 250 ms after the first, so a dragged slider writes once. Before writing, it reads the file again under `config.lock`, so whatever someone else wrote meanwhile (an editor, another Mac's sync, `dock2 config`) stays, with dock2's edits applied over it. It writes through a link to the file it names, since an atomic write at a link replaces the link and the dotfiles copy never hears of it.

**Mistakes are said, not fatal**, since a file shared between Macs meets older and newer dock2s. A key the file gets wrong (unknown, the wrong type, out of range) reads as its default, or as it was on a reload, and is a diagnostic with its line, in the log and in Settings. dock2 never removes a line it doesn't understand. Text that isn't TOML changes nothing on a reload. At launch dock2 then runs on a copy of the last text it could read (`config.last-good.toml`, not kept for `DOCK2_CONFIG`), and refuses writes until the file is fixed.

`dock2 config path | open | check | explain | get | set` works on the file directly, and a running dock2 hears the change as it hears an editor's.

## Where they start

The first launch copies the system Dock's pinned apps, tile size, auto-hide and its delays, slide speed, launch bounce and where windows minimise to (`SystemDockSettings`), each only where the file doesn't already say, since another Mac may have written it. For the keys dock2 overrides, the person's own values come from the journal when the Dock is already taken over. After that the two never touch.

`SettingsImport` carries the old defaults domain, named for dock2's bundle identifier, into the file and `state.json` once, only while each doesn't exist, so a file another Mac wrote wins. Every process that opens the standard store runs it first.

## The first launch

It runs while `onboarded` is unset, before the guard or any takeover. A journal a dead run left is given back first, and nothing else is touched until the last page, which writes the choices, sets `onboarded` and starts dock2. Closing the window earlier quits with the Mac as it was. `onboarded` is in the file, so a Mac reading another's skips the sequence. Its dock preview stands on a gradient, since `desktopImageURL` reports a fallback picture for the system's own wallpapers rather than the one showing.

## The window

Settings and the first launch are SwiftUI, and dock2's only ordinary windows; everything on the stage is AppKit. While either is open, dock2 is a regular app, with a menu bar and a place in ⌘⇥, and an accessory again once both close. Its own dock never shows it.

- Open at login is the file's `open-at-login`, applied to `SMAppService.mainApp` at every launch and change, from the bundle only.
- `ShortcutRecorder` keeps its control's size and tells SwiftUI where its text's baseline is, since SwiftUI reads none from an `NSView`. A representable left to size itself takes a Form row's whole width, and `LabeledContent` then puts it under its label as the window narrows.
- Above every section Settings lists what the file gets wrong, line by line, with a button to open it.
