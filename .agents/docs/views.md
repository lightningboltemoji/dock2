# Views

The panel's other screens are described, not drawn. A `ViewNode` is a list, a detail, a form or a grid, in the JSON `spec/plugins.md` defines. dock2's own views (Clipboard History, a section's "Show all") use the same vocabulary as a plugin's, so every screen looks and keys alike. `Plugins/demo` holds every kind in every variation, and a new kind or variation gets a screen there.

- A `ViewHost` owns each node: dock2's own code, or the plugin host. The renderer draws the node, tells the host what the person did, and redraws when the host says the node changed. An update of another kind brings that kind's component (`NodeScreen`) in place, as a sign-in form becomes the list it opens.
- `ViewsController` keeps a stack over search, each screen on it once. A push of one already there closes what's over it, and one on top is only focused. That's how Files, one object for dock2's lifetime, is reached while a view covers it.
- A view fills the panel at its largest, eight rows, on the pane. The field becomes its filter, or goes blank for a form or a detail, whose own controls take the keys.
- Esc clears the filter, then pops. The last pop gives search back its query, and since a session for the same query is kept, its results and selection too.

## The bar

The field's trailing end is the view's bar (`ActionsBubble`): one pill, "Actions ⌘K", or a form's submit with ⌘↩. Opened, it grows into a menu on the panel's own spring, nested concentric in the panel's corner, while the view fades behind it. While open it takes each key first: the arrows, ↩, an action's chord, Esc and ⌘K are its own, and any other key closes it and goes on, so typing reaches the field. dock2 says every key, in the bar and in Settings, so a view never describes its own.

A list or a grid with a scope has a bar along the panel's top too, with its pill (`ScopeMenu`) on ⌘P. The panel grows by that bar, so the pane keeps a view's size and a plugin lays out against the same room either way. Only one of the two menus is open at a time.

## Lists and grids

- A list is `RowsView`, or `FlowView` for `layout: flow`, the two behind `ItemsView`. Both make views only for the rows in sight and one either way, and ask for icons as rows come into sight, so two thousand items scroll and filter at typing speed. A row's marks are drawn as one image for its width.
- dock2 filters by title and keywords with `Matcher`, best match first, sections kept. With `filtering: owner` the text goes to the host once typing pauses, each with an id, and an answer older than one already shown is dropped.
- A node's `selected` is taken only when it differs from the last one given, and held until its item is among the rows unless the person types or moves first. So a plugin redrawing as its data arrives never pulls the selection back.
- A list beside a `preview` has compact rows and the selected item's detail beside it. Items with `children` make a tree (`ListNode.rows`). A flow is never a tree.
- A list read from the top is a flipped document, given to its clip view again as it flips, since a clip view takes its document's flippedness only as it's given one.
- Every scroll view with a scroller is an `OverlayScrollView`. AppKit writes `legacy` over a style that's set, and a legacy track stands down the content's side whether anything scrolls or not.
- A truncating label's intrinsic width is a few points short, so whole menu rows are measured with `sizeThatFits`.

## Actions and keys

An action is ↩ if first, ⌘↩ if second, and its own chord if it has one. A plugin may bind only ⌘ or ⌘⇧ with a letter dock2 leaves it (`PluginChord`: not ⌘K ⌘P ⌘W ⌘Q, nor the text-editing chords), and any other is taken off as its view arrives. A destructive action asks first.

## Feedback

`Feedback` is one capsule, a piece of the grown panel in small. A toast floats just above the glass's top edge and rides it in an anchor view played from the body's own track, so a button is clicked where it will stop. A confirmation stands there too, with its keys. A notice after a dismissal stands where the field was, for longer the longer its sentence. Clicks pass through a capsule without buttons. Each is announced to VoiceOver.
