# Icons

## The person's own

`[icons]` gives any tile an icon of the person's: the Files tile, or an app keyed as `pinned` names it. An entry is a compiled Icon Composer catalog and which of its icons, one of Cairo's pictures on a colour (filled or not), or another app's own icon.

- `AppDirectory` is the one resolver. An entry's `icon` is what dock2 shows, and its `own` is the app's own. Everything that shows an app as an app asks it: the dock and the puck, a minimised window's corner, search's app rows, Open With, a plugin's view naming an app. A file keeps `NSWorkspace`'s icon, since its bundle hasn't changed.
- Another app's icon is that app's own, never what it wears, so two entries can't lead round to each other.
- The Files tile's own icon is a folder on dock2's violet plate, so it's never taken for Finder's tile beside it. Violet is dock2 speaking about itself, and no plugin tint names it.
- A path in `[icons]` is relative to the folder of the file a link leads to, so an `icons/` folder beside a config kept in a dotfiles repo travels with it.
- A file's mistakes are diagnostics on its entry's line, shown in Settings beside the file's own.

**A catalog is drawn as macOS draws an app's.** `NSWorkspace.icon(forFile:)` reads a bundle's `CFBundleIconName` out of its `Assets.car`, the glass and the system's icon style included. So `IconShim` writes, for each icon worn, an `.appex` with no executable holding a copy of the catalog. An `.app` without an executable is drawn with the prohibited badge, and with one LaunchServices registers it; a `.bundle` is drawn as a generic bundle. IconServices caches by path, so shims are named by the catalog's SHA-256 and a changed catalog is a new shim. `IconCatalog` reads a catalog with `assetutil --info`, which every macOS has. What it read is kept by hash in `Icons/catalogs.json`, so every launch after the first draws each icon from the first frame.

## Plates

`IconPlate` is what Cairo's pictures, and every icon dock2 draws among apps', stand on. It blends two of Icon Composer's plates for an empty icon, filled black and filled white: `black + (white − black) × colour`, channel by channel in Display P3's encoded values, premultiplied. That comes within about a level of Icon Composer's own, but for the rim. `Resources/plates.py` renders the two with `ictool`, which only Icon Composer has, so the PNGs are committed.

- **Among apps' icons** (search's commands and plugin rows, plugin tiles, Settings → Plugins), an icon stands on the plate in a row's icon box, so the plate is the size of the app icons' beside it. A symbol is white at 0.6 of the plate for every symbol, so SF Symbols' optical balance holds, and smaller only where it would pass 0.86 of the plate (play/pause). In a view's list a symbol is a glyph instead.
- **A Cairo picture** (`PixelArt`) fills its ink black and its inside white: the paper that can't reach the edge through a side, so a line that steps diagonally still closes. Each of its pixels is a whole number of the screen's, and below 3/4 of a screen pixel apiece it scales smoothly instead.

## An app's own drawn icon

Calendar's day and Clock's time come from a Dock tile plug-in (`NSDockTilePlugIn` in the app's `Info.plist`), which the Dock loads whether or not the app runs. `DockTilePlugIns` hosts any app's, the system's included, in a `dock2-tile` of its own (`Helpers/dock-tile`) for as long as the app has a tile.

- The helper gives the plug-in an `NSDockTile` whose `display` renders at 512 px in Display P3 and writes a PNG to stdout, at most ten a second. It ends when its stdin does, so with dock2. One that crashes is restarted three times.
- It's the app's code, so it runs disclaimed (`Disclaim`) with only `HOME` and `TMPDIR`. Only the helper has `disable-library-validation`, without which the hardened runtime refuses other teams' plug-ins.
- CoreGraphics keeps a scaled copy of every image drawn into a bitmap, hundreds of MB before it lets any go, so the helper empties that cache after each picture (`CGRIPImageCachePurge`, private). A helper past 250 MB at two looks a minute apart is a notice.
- A badge it sets is ignored, since dock2 reads every app's off the Dock. An icon an app sets in memory alone (`applicationIconImage`) reaches only the Dock: no API reads it, and the hidden Dock's tiles are where a capture finds nothing.

## Limits

Cairo's pictures are drawn in the Default style only: which of Dark, Clear and Tinted the system shows isn't read from anywhere. A catalog replaced in place is read again only when `[icons]` changes or dock2 starts. An entry written as a table of its own (`[icons."com.apple.Safari"]`) is read, but Settings can't replace it.
