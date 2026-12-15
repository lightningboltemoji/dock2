# Clipboard history

Kept on this Mac only, encrypted at rest, never synced.

## Capture

macOS posts nothing when the pasteboard changes, so `PasteboardWatcher` looks at its change count four times a second and reads it when the count moves.

- While `accessBehavior` is `.ask` or `.alwaysDeny` the history pauses, rather than raise an alert at every copy.
- Every write dock2 makes goes through `OwnWrite`, which marks it with nspasteboard.org's `org.nspasteboard.source` naming dock2. A put-back is the history's own and isn't kept again. What dock2 copies for the person is kept as dock2's. A copy another app marks so is credited to that app, ignored apps included, rather than to the app in front.
- Starting, it touches what's on the pasteboard, so any alert macOS raises answers the person's choice rather than a later copy, and keeps none of it: who copied it is no longer known, and an ignored app's copy mustn't be filed under the app in front.
- `ClipboardPolicy` decides from the types and the app in front, never the contents. nspasteboard.org's concealed, transient and generated markers and the ignored apps (password managers out of the box) are left out, and so is anything over 10 MB. Plugins' concealed copies carry the marker, so the history never keeps them.
- An image is kept compact: its PNG, JPEG or HEIC if the copy has one, else its TIFF re-encoded as PNG, since macOS hands TIFF over uncompressed (13 MB for 600 × 400). So the size cap measures the picture.
- One copy is one entry, by a digest of its first kept type's bytes and its kind. Copying it again moves it to the top.

## The store

`ClipboardStore` keeps `Clipboard/index.sealed` and an `<id>.sealed` per entry, each an AES-GCM box, written atomically on a queue of its own and read on demand.

- The key is a generic password in the login keychain when dock2 runs from its bundle. Outside the bundle, or with `DOCK2_KEY_STORE=file`, it's a file only the person can read, since the Keychain trusts only the build that made the item and would ask at every rebuild.
- Key calls never run on the main thread, nor does the main thread wait on one. An entry's data, read synchronously for a paste or a preview, is opened only with the key the history opened with.
- A withheld key (a locked keychain, a refusal) is no empty history. dock2 writes nothing over the store, keeps new copies in memory, tries again at each copy, and merges once it opens. Settings → Clipboard says the history isn't being saved meanwhile. An index the key doesn't open is set aside under another name before a fresh one starts.

## Using it

- ↩ pastes: the entry is written, dock2 lets go, and ⌘V is posted at the HID tap 0.15 s later, once the app in front has its window's keys back. That needs Accessibility. Without it, ↩ copies and says "Copied — ⌘V to paste", and the first time, why.
- Delete keeps the entry, its place and its data, registered with the stage window's undo manager, the one the field's typing uses, so ⌘Z undoes whichever came last. The host drops what it registered when the history closes.
- The text preview escapes Markdown, so a copied asterisk stays one. Search matches the first 2,000 characters of a copy's text, folded, kept in the sealed index.
