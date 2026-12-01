# Operations

What Files does to files, and how it keeps out of the way while it does it.

## The clipboard

- **⌘C** copies the selection as files: any app can paste them — Finder, Mail, a chat.
- **⌘V** pastes files copied anywhere, as copies, where Finder's columns paste: into the folder selected, else
  into the folder holding the selection. Pasted into the folder selected, they show in its column and the
  selection stays on it.
- **⌘⇧V**, or Finder's **⌥⌘V**, moves them there instead.
- **Copy Path** copies where the selection is, as absolute paths, one to a line.
- **Copy Contents** copies one file's text, or its picture, for pasting where a file would not go. A file
  over 10 MB asks first, in a toast, since that much is likely a mistake.
- Clipboard history keeps copied files, as references ([clipboard](../clipboard.md)).

## The operations

| Operation | Keys | |
| --- | --- | --- |
| copy | ⌘C then ⌘V; a drag, with ⌥ on one volume | on one APFS volume, a clone: instant, and taking no space until one of the copies changes |
| move | ⌘C then ⌘⇧V; a drag, with ⌘ across volumes | on one volume, a rename and instant; across volumes, a copy, the original removed once the copy is whole |
| duplicate | ⌘D | named as Finder names a copy |
| new folder | ⇧⌘N | made where ⌘V pastes, with its name ready to type |
| rename | ⌘K or a right-click → Rename; a slow click on a name selected in the column with the keys | |
| move to Trash | ⌘⌫ | the system's Trash. **Open:** whether Finder's Put Back works for what dock2 trashes |
| delete at once | ⌥⌘⌫ | after a confirmation |
| eject | ⌘E; ⏏ on its row or its place | a disk, the whole device; a share, alone; a server, every share mounted from it. Files in the volume leave for its server, or Home |

Trashing or deleting moves the selection as Finder does, so the keys can carry on: to the item after the
last one that went, whatever order they were picked in, or to nothing when they reached the end of the list,
where ↓ starts again from the top and ↑ from the bottom.

_Later_: Compress; tags; renaming many at once; operations that need an administrator's password — until
then Files says so, and offers Open in Finder.

## Conflicts

A name that already exists asks inline, in the panel — Replace, Keep Both or Skip, with "for all" when more
are coming — never in a window of its own. Keep Both numbers the newcomer, as Finder does. What Replace puts
aside goes to the Trash, so undo brings it back. A copy into the folder it is in is a duplicate.

## Progress

An operation that takes longer than a moment shows as a row at the top of the view, and as a ring on a
tab's pill when that tab's folder is where it is going. It carries on when dock2 is dismissed, and the Files tile
shows its progress meanwhile. ⌘. or the row's button cancels it; a cancelled copy leaves nothing half-made.

## Undo

⌘Z undoes the last operation and ⇧⌘Z redoes it — a copy removed, a move moved back, a rename reverted, a
trashed item put back, an empty new folder removed — for as long as dock2 runs.

## Errors

A file that cannot be read, written or found says so on its row, in words, with what to do about it: allow
access ([access](access.md)), or open it in Finder.
