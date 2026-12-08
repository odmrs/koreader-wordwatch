# How Word Watch works

This page explains how the plugin counts, for contributors and for anyone who wants to check the numbers.

## The problem

Counting how often a word appears "while you read" sounds simple, but page numbers make it unreliable. Change the font size and every page number changes. Turn back a page and the same text is shown again. Open the book on another device and the layout is different. A count tied to pages would grow every time you did any of these.

## The idea: count source positions, not pages

KOReader's EPUB engine (CREngine) identifies every character of a book by an **XPointer**, a path into the book's HTML such as `/body/DocFragment[2]/body/p[1]/text().0`. An XPointer depends on the book's structure, not on the font or the screen. Word Watch records each occurrence of a watched word by the XPointers of its first and last character, so:

- the same occurrence always has the same identity, whatever the layout;
- the database refuses a second record of it, so revisits, redraws, font changes and reopening add nothing.

The book itself is identified by the SHA-256 hash of its file. A copied or renamed file keeps its counts, while a different edition is a different book.

## What happens on each page

1. KOReader sends a `PageUpdate` event when a page is shown. Word Watch waits 0.4 seconds, so pages flipped through quickly are not read.
2. `wordwatch/document.lua` walks the words of the visible page with CREngine's word cursors. It works in small slices between screen refreshes, so reading never stalls, and it stops at 4096 words or 256 KiB.
3. The text is split into words by the language module (`wordwatch/languages/english.lua`). Only words you watch are kept, and only if a part of them is actually visible on screen.
4. `wordwatch/store.lua` saves the new occurrences in one SQLite transaction. Either all of a page's counts are saved, or none are.

If the page turns again before step 4, the old result is dropped. If the engine cannot give an exact position, the page is skipped and the reason is written to KOReader's log. A page number is never used as a substitute.

## Baseline

When you tap **Watch word**, the visible page is read first. Its occurrences of the word are saved as *baseline*: they hold a place in the database, so they can never be counted later, but they are not part of the count.

![Three pages of the test book. On the first, the word lantern is boxed with a thin line; on the second and third, with a thick line.](images/pages.png)

*The test book, as rendered by KOReader's engine. Page 1, where you press Watch, is baseline (thin boxes, not counted). Page 2 adds 2 and page 3 adds 1, so the count is 3. "Lanterns" is a different word and is not boxed.*

## Words

The English module keeps letters with Latin-script case folding, so `Lantern` and `lantern` are one word. Internal apostrophes and hyphens are part of a word (`can't`, `self-aware`); a soft hyphen is ignored; `--` separates words. A word mixed with another script or with digits is skipped as a whole, so `he` is never found inside `he中文`. Forms of a word are not grouped: `lantern` and `lanterns` are counted separately.

**French** uses the same rules, then splits an elided article or pronoun (`l'`, `d'`, `j'`, `qu'`, `jusqu'`…) from the word after it, so `l'homme` counts as `homme`. Words where the apostrophe belongs, such as `aujourd'hui`, stay whole. The engine sees `l'homme` as one word, so the plugin steps over the prefix character by character to anchor `homme` alone. The book's language tag picks the module; books in other languages use the English rules.

A new language is a module with `code`, `normalize(text)` and `tokens(text)`. See [CONTRIBUTING.md](../CONTRIBUTING.md).

## Underlines

The plugin registers itself as a view module, so KOReader calls it after drawing each page. It underlines the watched occurrences found by the last read of that page with a dashed line, so they never look like a highlight drawn with KOReader's solid underline. When the page read finishes, only the area of those words is refreshed, which keeps e-ink flashing to a minimum. A page turn clears the underlines until the new page has been read.

## Storage

The database lives in KOReader's `settings/wordwatch.sqlite3`.

| Table | Holds |
|---|---|
| `watches` | Each word, its status (active, learned, stopped) and current tracking round |
| `epochs` | One row per tracking round, with its count |
| `books` | Book hash and title |
| `encounters` | One row per occurrence: word, round, book, position, and whether it was baseline |
| `book_counts` | Count per word, round and book |

The primary key of `encounters` is the word, round, book and position, which is what makes each occurrence count once. Watching a word again starts a new round from zero.

On opening, the database is checked. A damaged or unknown file is never replaced or reset; the plugin explains the problem and leaves the file alone, so no counts are lost.

## Exports

CSV and JSON exports are written to a temporary file and then renamed, so a failure never leaves half a file. CSV cells that a spreadsheet could run as a formula are prefixed with an apostrophe. Exports contain book titles, never file paths or hashes.

## Tests

- `tests/test_core.lua`: word splitting and exports.
- `tests/test_store.lua`: the database, with real SQLite: duplicates, rounds, rollback, locks and damaged files.
- `tests/test_plugin.lua` and `tests/test_ui.lua`: the page reader and the plugin's lifecycle, with stand-ins for KOReader.
- `tests/engine.lua` and `tests/engine_fr.lua`: the page reader against KOReader's real engine, in English and French, including font changes and reopening.
