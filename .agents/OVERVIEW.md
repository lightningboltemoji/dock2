# Overview

dock2 puts the Dock, Spotlight and Finder's windows in one place. Its dock is drawn to the system Dock's measurements. Start typing and a search field rises out of it, and the same panel grows into a column browser (Files), clipboard history, and views from sandboxed WebAssembly plugins. While it runs, it hides the system Dock and takes over the shortcuts it needs. When it stops, it gives them back. It runs on macOS 26 and later, on arm64, at the bottom of the main display.

## Tenets

When two goals collide, these decide:

1. **The Mac is never left changed.** Every system behaviour dock2 takes over is journaled before it changes, and given back on any exit: a quit, a crash, `kill -9` or power loss.
2. **It looks like macOS, measured.** Every number that imitates the system is measured off the real thing (Accessibility frames, screenshots, pixel profiles), never recalled. A new surface starts from the system's nearest one.
3. **The dock is where apps are.** An app found by search lights up at its tile. Spatial memory is the one advantage nothing else on the Mac has.
4. **Nothing floats.** What dock2 shows lives on the dock or in the panel above it, and comes and goes with them. Settings and the first launch are its only windows.
5. **Keyboard first, mouse unchanged.** Everything has a key, and the mouse does what it does on the Dock.
6. **Results hold still.** The same query gives the same order, nothing moves under the selection, and a late result joins the far end of its section rather than making the first frame wait.
7. **No permission before its feature.** The dock asks for nothing. A feature asks when it's first offered or used, says why, and still works, in a lesser way, without the permission.
8. **Plugins are guests.** They describe and dock2 draws. They reach only what they were granted, and they can't slow dock2 down.
9. **Private API on stated terms.** Each use is looked up by name at runtime, named in one place and checked before use, with a fallback for when it's missing. Correctness never depends on it.

Not doing: an event tap or Input Monitoring (dock2 sees keys only while it has the keyboard); writing the person's shortcut preferences (System Settings stays the record); replacing Mission Control, Spaces, the desktop, or Finder's handling of folders other apps open, all of which stay the system's.

## Shape

```
Dock2TOML     TOML 1.0, read with every value's place in the text, edited in place
    ▲
Dock2Core     pure: geometry, motion, models, reducers, the journal, settings' schema, the plugin protocol
    ▲
Dock2System   the Mac without windows: takeovers and the guard, settings' store, apps, files, the system Dock
    ▲
Dock2Plugins  the plugin host, around DockWasm (wasmtime, Engine/)
    ▲
Dock2Shell    the windows: the stage, the glass, the dock, the panel, Files, Settings; AppController wires them
    ▲
dock2         one executable: the app, the CLI, --restore and the guard
```

- `Dock2Calc` stands beside the line, asked only by `Dock2Shell`: fend's calculator, built from `Calculator/`.
- The guard gives everything back from a process with no UI, so nothing it runs sits above `Dock2System`.
- `Dock2Core` uses Foundation and CoreGraphics' geometry types only, and is unit-tested. Its reducers (`Interaction`, `AutoHide`) are pure, and a driver in the shell performs their effects.
- Ownership is a tree under `AppController`. A child talks upward through closures its owner sets, not through singletons.
- Rust builds as static libraries wrapped in XCFrameworks by the Makefile, since SwiftPM can't run cargo: the engine (`Engine/`), the calculator (`Calculator/`). The plugins (`Plugins/`) build to WebAssembly.

## Map

Where each area's code is, and what to read before changing it. This is the only place code and docs are linked. `spec/` is the contract between dock2 and the plugins it runs; `.agents/docs/` describes how ours work.

| Area | Code | Read |
| --- | --- | --- |
| Takeovers: the system Dock, hot keys, Show in Finder; the journal and the guard | `Sources/Dock2Core/Takeovers.swift`; `Sources/Dock2System/`: `Takeovers.swift`, `SystemDock.swift`, `HotKeyTable.swift`, `FileViewerTakeover.swift`, `PreferenceDomain.swift`, `Guard.swift`, `InstanceLock.swift`; `Sources/Dock2Shell/App/GuardKeeper.swift`; `Sources/dock2/Restore.swift` | `.agents/docs/takeovers.md` |
| The stage and the glass | `Sources/Dock2Shell/`: `Stage/`, `Glass/` | `.agents/docs/glass.md` |
| The dock: tiles, the sideline, badges, minimised windows, auto-hide | `Sources/Dock2Core/`: `Dock*.swift`, `Sideline*.swift`, `AutoHide.swift`, `EntryMotion.swift`, `NumberMotion.swift`, `LabelMetrics.swift`, `MinimisedWindowMatch.swift`, `AppRef.swift`; `Sources/Dock2System/`: `RunningApps.swift`, `AppDirectory.swift`, `AppLink.swift`, `AppWindows.swift`, `SystemDockItems.swift`, `WindowCapture.swift`; `Sources/Dock2Shell/Dock/` | `.agents/docs/dock.md` |
| Icons: the person's own, plates, apps' Dock tile plug-ins | `Sources/Dock2Core/`: `TileIcons.swift`, `PictureIcon.swift`, `PixelArt.swift`, `CairoPicture.swift`, `IconCatalogContents.swift`; `Sources/Dock2System/`: `IconCatalog.swift`, `TileIconFiles.swift`, `DockTilePlugIns.swift`; `Sources/Dock2Shell/`: `Views/IconPlate.swift`, `Dock/PictureIconImage.swift`, `Settings/IconsSettings.swift`; `Helpers/dock-tile/`; `Resources/Plates/`, `Resources/plates.py` | `.agents/docs/icons.md` |
| The panel and the keyboard: who has it, the field, its forms, global shortcuts | `Sources/Dock2Core/`: `Interaction.swift`, `PanelMetrics.swift`, `FieldForm*.swift`, `GrowthMotion.swift`, `ShortcutAction.swift`, `ReservedKeys.swift`, `KeyName.swift`; `Sources/Dock2Shell/`: `Panel/`, `App/InteractionController.swift`, `App/GlobalShortcuts.swift`, `App/PointerMonitor.swift`; `Sources/Dock2System/HotKeys.swift` | `.agents/docs/panel.md` |
| Search and the calculator | `Sources/Dock2Core/`: `Matcher.swift`, `SearchSession.swift`, `FileRanking.swift`; `Sources/Dock2System/`: `AppCatalog.swift`, `FileSearch.swift`, `Usage.swift`; `Sources/Dock2Shell/Search/`; `Sources/Dock2Calc/`; `Calculator/` | `.agents/docs/search.md` |
| Views: lists, details, forms, grids, the bar, feedback | `Sources/Dock2Core/`: `ViewNode.swift`, `ListTree.swift`, `FlowLayout.swift`; `Sources/Dock2Shell/`: `Views/`, `Panel/Feedback.swift` | `.agents/docs/views.md` |
| Files: columns, the path bar, servers, operations, access, Get Info | `Sources/Dock2Core/`: `FilesState.swift`, `FileNaming.swift`, `FileInfoText.swift`; `Sources/Dock2System/`: `DirectoryListing.swift`, `FileInfo.swift`, `FolderListings.swift`, `FileOperations.swift`, `FileProblem.swift`, `FileContents.swift`, `FileAccess.swift`, `OpenWith.swift`, `Places.swift`, `Servers.swift`, `NetworkBrowser.swift`, `LocalNetwork.swift`; `Sources/Dock2NetFS/`; `Sources/Dock2Shell/Files/` | `.agents/docs/files.md` |
| Clipboard history | `Sources/Dock2Core/Clipboard.swift`; `Sources/Dock2System/`: `Pasteboard.swift`, `ClipboardStore.swift`; `Sources/Dock2Shell/Clipboard/` | `.agents/docs/clipboard.md` |
| Plugins: the engine, the host, Now Playing, Bitwarden, the demo | `Sources/Dock2Core/`: `Plugin*.swift`, `XPCValue.swift`, `HTTPResponseParser.swift`; `Sources/Dock2Plugins/`; `Sources/Dock2System/`: `NowPlaying.swift`, `Disclaim.swift`; `Sources/Dock2Shell/Plugins/`; `Sources/dock2/PluginCommand.swift`; `Engine/`; `Plugins/`; `Helpers/now-playing/` | `spec/plugins.md`, `.agents/docs/plugins.md` |
| Settings, the config file, the first launch | `Sources/Dock2TOML/`; `Sources/Dock2Core/`: `Settings*.swift`, `SettingCodec.swift`; `Sources/Dock2System/`: `Settings*.swift`, `SystemDockSettings.swift`, `LoginItem.swift`; `Sources/Dock2Shell/`: `Settings/`, `Onboarding/`; `Sources/dock2/ConfigCommand.swift`; `config.example.toml` | `.agents/docs/settings.md` |
| Permissions: TCC, Full Disk Access, Local Network | `Sources/Dock2System/`: `PromptedPermission.swift`, `FileAccess.swift`, `LocalNetwork.swift`; `Sources/Dock2Shell/Settings/SettingsView.swift` | `.agents/docs/permissions.md` |
| Control and observing: the socket, `dock2 debug`, recording, synthetic input | `Sources/Dock2Core/Control.swift`; `Sources/Dock2System/ControlSocket.swift`; `Sources/Dock2Shell/App/`: `ControlRouter.swift`, `SummonButton.swift`; `Sources/dock2/ControlCommandLine.swift` | `.agents/docs/observing.md` |
| Builds, CI, release | `Makefile`, `Package.swift`, `Resources/`, `.github/workflows/` | `.agents/docs/release.md` |
