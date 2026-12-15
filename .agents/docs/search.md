# Search

## Holding still

Every change to the field starts a `SearchSession`. Its sources start together, and its first frame comes when every source has answered or 50 ms after the keystroke, whichever is first. The first frame (`freeze()`) picks the top hit and fixes the order. After it, a result only ever joins the far end of its section. A first frame with nothing in it lets the first result to arrive be the top hit.

- Rows run upward from the field: the top hit, then each section's best three (five for Files) under its title, in a fixed order: Calculator, Apps, Commands, Clipboard, Files, then each plugin. A title counting more than it shows is a row, and ↩ on it shows the whole section ("Show all", Files' in Files).
- The selection follows a row's identity (`app:`, `file:`, `cmd:`…). The calculator's is `calc` whatever it answers, so its row holds its place as the query changes.
- A list's rows keep their views while they stay in it (`RowsView`, by id), so a list changing under typing never jumps: a row still there springs to its new place, a new one fades in, and one gone fades where it was.
- While file results show, their folders are watched, and a result whose file goes dims in place until the next keystroke.
- The selected app wears its tile's ring and label (the echo) only if it has a tile: the dock never changes shape for a selection.

A query that starts with `~` or `/` is a path, and the panel becomes Files there.

## Matching and ranking

`Matcher` folds case, diacritics and width, and splits names into words at spaces, punctuation, case changes and letter–digit changes. A match is exact, a prefix, word prefixes in any order, initials, or (for apps and commands) a subsequence, ranked in that order, then by the source's signal, then name and identity. A name's keywords count with it, the query's words falling across both.

- `LearnedPicks` (`picks.json`) puts the result chosen for a query first for that query and for longer ones still matching it, the longest query's pick winning. It's all search learns.
- `Usage` (`usage.json`) counts what dock2 opened, decayed by recency: an app wherever dock2 opens it, and a command as it runs. The system's use count and last use only break ties between apps.

## Sources

- **Apps**: `AppCatalog` walks `/Applications`, `/System/Applications`, CoreServices' Applications, `~/Applications` and Finder, three folders deep, following links to apps but never entering a bundle, watched with FSEvents. It skips dot-files itself rather than with `skipsHiddenFiles`, since Safari in `/Applications` is a symlink flagged hidden.
- **Files**: `MDQuery`, synchronous on a queue of its own, capped at 2,000, one `kMDItemDisplayName == "w*"cdw` per word, apps left out. One or two characters search only the near places and what was used in 90 days. Spotlight takes no condition on `kMDItemPath`, so noise can't be left out of a query, only ranked down after it (`FileRanking`). A cold query takes up to a second, a warm one about 20 ms. A protected folder is searched only where looking asks nothing (`FileAccess.isClosed`), the rule Files' locks follow.
- **Commands** are dock2's own (Settings, Clipboard History, Toggle Auto-hide, Quit Dock2) and the plugins'.
- **Clipboard** matches entries by title, file names and the first 2,000 characters of a copy's text.
- **Plugins** answer in their own sections, whenever they answer.

## The calculator

dock2's own, not a plugin, so its answer comes before every source's. `Calculator.asks` decides what's a question: a digit, and more than a number with a word on it, since fend takes a lone letter for a unit and "4k" for 4000. fend's preview then drops errors, the question restated, unit types, and answers longer than a line.

`dc_answer` (`Calculator/`) is safe for any input. It refuses a question past 256 bytes. It runs fend on a thread of its own with an 8 MiB stack, since fend parses by recursion and a dispatch queue's 512 KiB overflows within a hundred parentheses. It interrupts fend at the budget, since exact arithmetic never finishes 9^9^9. It turns a panic into no answer, so the calculator crate unwinds where the engine aborts. Decimals follow the locale's separator, the one locale setting fend has. ↩ copies the answer and records no learned pick: a question has one answer. There's no currency: fend asks its host for exchange rates, and dock2 gives none.
