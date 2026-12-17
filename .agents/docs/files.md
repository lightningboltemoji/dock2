# Files

Files stands in for Finder's windows: a column browser with tabs, grown from the panel. One `FilesScreen` lives as long as dock2, so it opens where it was left. The desktop, Put Back and every folder another app opens stay Finder's, since macOS gives folders to Finder alone. Files changes no permissions or owners, and never asks for an administrator's password.

## Where it is

`FilesState` holds up to six tabs, each a chain of columns from home, or from its volume's root outside home (a share's server's column before it). A tab has three folders that can differ:

- `folder` is the column with the keys, which the path bar shows.
- `deepest` is the last column open, and is the tab to anything outside it: its pill, a drop on it, Copy to and Move to.
- `destination` is where a paste or a new folder goes, as in Finder's column view: the folder selected in `folder`, else `folder`.

The Trash is the home folder's `.Trash`, a root of its own as a volume is, so its columns start at it. A Trash of another disk or of iCloud Drive, which Finder's Trash shows with it, isn't there. Things arrive only by being trashed: a drop on it trashes, and nothing is pasted or made in it.

Every URL has one spelling (`URL.canonical`): a folder's gains a trailing slash once it exists, and a listing resolves `/tmp` to `/private/tmp`. Without that, an item can be unequal to itself. A column's folder may also be a URL that's no file's (Network, a server, a share not mounted), which `canonical` leaves as it is.

## Listing

`FolderListings` reads folders off the main thread, since a read takes as long as the folder has items. What a folder last held stands until a new read lands, so a folder read again neither empties nor loses its selection. A read waits 10 ms first, so a small folder is there on the frame that asked. One read runs at a time per folder, and one no longer shown is cancelled between items, since reads left running queue ahead of the one wanted. What needs an item only the listing holds waits for it (`whenListed`). A kqueue vnode source on each folder shown relists it.

## The columns

They're Finder's column view on the pane's grid, the person's size, kept per Mac (`Settings.filesSize`). As many slots stand across as come nearest the width four have at Files' first size, each a whole number of points (`PanelMetrics.filesSlots`), so columns change in number as it widens rather than leave part of one showing. Each column is an `NSTableView`, for its keys, type-select, drags and accessibility, which needs some working round:

- A plain click on what's already selected changes nothing the table reports, so `ColumnTable` reports it (`onReselect`), and Files takes the keys back to that column as Finder does.
- The window gives a clicked table the keys before its `mouseDown`, so whether it had them is Files' focus as last shown (`hasKeys`), not the first responder.
- The table's own outline of a right-clicked row is a full-width square box, so `ColumnTable` hands back the menu without the table's handling, and the row draws a ring instead.
- A table's drag handling never asks `NSSpringLoadingDestination`, so the column times spring-loading itself.
- A wheel or swipe that starts sideways is handed on whole to the strip (`ColumnScrollView`), giving up responsive scrolling to see every event.

The strip scrolls by whole columns to show the keys. A change made by a click holds the strip where it was (`holding`), so columns closing leave empty slots rather than slide what was clicked from under the pointer. Quick Look's card lies over the columns, which go transparent rather than hidden: hiding the column with the keys would take them from it. Get Info's card (⌘I) lies over them the same way, and follows the selection, or with nothing selected the folder in view, as Finder's inspector does. It only shows: what Finder's Get Info edits (the name, tags, comments, Locked, permissions) is still Finder's. A folder's size is a walk off the main thread (`SizeWalk`) that passes over closed folders, saying "At least" when it did.

## The path bar

`PathBar` is the place holding the folder, a breadcrumb of the folders inside it, then the tabs. `~`, `/` or ⇧⌘G turn it into a text field, where Tab completes (`PathInput`). ⌘F searches the folder: Spotlight scoped to it, plus a walk for what Spotlight hasn't indexed, stopped after 50,000 items or 1.5 s and passing over folders that would prompt. While its field is edited, the text-editing chords are the field's, not Files' commands.

## Servers

`Servers` groups mounted volumes by `volumeURLForRemounting` into `smb://<host>` places. Network is `NetworkBrowser` (`NWBrowser` on `_smb._tcp`). A server's shares are fetched once through the SMB NetFS plugin (`ShareListing`), whose header `Dock2NetFS` carries, since `import NetFS` leaves it out. A share mounts as it's selected (`NetFSMountURLAsync`), as in Finder's columns.

- Eject unmounts a share with `unmount(2)` alone, since `FileManager.unmountVolume` on one share unmounts every share of its server.
- macOS's sign-in window (`NetAuthAgent`) activating dismisses dock2, whose window sits above it. Once the mount it asked for is done, Files comes back.
- SMB alone. NFS has a NetFS plugin of the same interface, unused.

`LocalNetwork` says whether macOS lets dock2 onto the local network: a UDP connection to the mDNS group, which sends nothing, held open while Files shows anything remote. Its path is refused while the switch is off or the prompt unanswered. A Bonjour browse is answered either way, so it says nothing. Refused, a server on the local network by its name isn't tried, and a server reached some other way (a VPN's) that doesn't answer is laid at Local Network's door.

## Operations

`FileOperations` runs one job at a time on a queue of its own.

- A copy is `copyfile` with `COPYFILE_CLONE | COPYFILE_RECURSIVE`, a clone on one volume, written under a hidden name and renamed when whole, so a cancelled one leaves nothing. A clone reports no bytes, so progress counts files as they finish.
- copyfile's callback stops at the first file it can't read. Told to carry on, copyfile skips the file, and a move across volumes (a copy, then a removal) would remove it with its source. On a data error it retries for as long as the job runs.
- A name already taken stops the job for the banner's question, answered on the main actor while the queue waits. What a Replace puts aside goes to the Trash only once the newcomer is ready.
- Undo and redo replay the job's records. A job that fails partway is recorded as far as it went.
- After a trash or delete, the selection passes to the item after the last one gone (`FilesState.successor`), as Finder's does.
- `FileProblem` names the item an operation failed on and what would help: a privacy denial (EPERM without Full Disk Access) offers Allow Access…, while a locked file (EPERM too, under `uchg`) and a file's own permissions (EACCES) offer Show in Finder.

Open With is LaunchServices' list, as Finder's is. Remembering an app for a type makes macOS ask in its own alert, whose refusal arrives as a generic error, so the type's default is read back instead. A yes also drops each file's own app, an extended attribute no API clears, which would otherwise outrank the type's. Copy Contents takes text by type, else by its first 8 KB being UTF-8 with no NUL, since `.gitignore`, `.env` and TypeScript's `.ts` (video, to macOS) have no text type.

## Access

Without Full Disk Access, Desktop, Documents and Downloads (unless the person allowed them) and other apps' containers show locked, rather than raise a prompt by looking. So does the Trash, which macOS refuses without asking.

- Nothing inside a closed folder is looked at or watched. Opening one to watch raises the prompt and waits on it, and the main thread with it. A reveal, a typed path or a search result inside one goes to the closed folder holding it.
- A path is judged by its spelling (`FileAccess.isClosed`: case ignored, the Data volume's firmlinks undone), which is cheap enough for every item in a listing. The one folder about to be listed, watched or completed is also judged by where its links lead.
- Show in Finder from another app hands dock2 the items, and LaunchServices brings dock2 forward. dock2 gives the front back to the app that asked, explicitly, since under cooperative activation deactivating leaves it nowhere. Only once dock2 has resigned does Files take the keyboard, since a panel made key while dock2 is active loses it as dock2 resigns.
