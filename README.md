# Word Watch for KOReader

[![CI](https://github.com/odmrs/koreader-wordwatch/actions/workflows/ci.yml/badge.svg)](https://github.com/odmrs/koreader-wordwatch/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/odmrs/koreader-wordwatch?include_prereleases)](https://github.com/odmrs/koreader-wordwatch/releases)
[![License: GPL v3](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)](LICENSE)

Word Watch is a KOReader plugin for language learners. Long-press an unfamiliar word, choose **Watch word**, and keep reading. The plugin then counts how many times that exact word appears in the pages you open afterwards, and in how many books. Use the counts to decide which words deserve a flashcard.

It is an independent community plugin, not part of KOReader and not endorsed by the KOReader project. It works offline, with no account, network access or AI service.

[Português (Brasil)](README.pt-BR.md)

![Three pages of the test book with the word lantern boxed: thin boxes on the first page, thick boxes on the next two.](docs/images/pages.png)

*Watch "lantern" on the first page: those occurrences are the baseline (thin boxes) and do not count. The next pages add 2 and 1 (thick boxes), so the count is 3. "Lanterns" is a different word.*

## What it counts

- **New occurrences displayed.** Every time a watched word is shown on a page after you started watching it. Two occurrences on one page count as two.
- **Baseline.** Occurrences already on screen when you press Watch never count, not even after a redraw.
- **Once per position.** Each occurrence in the book counts once, however often you turn back to it. Font changes, reopening the book and copies of the same file do not add counts, because positions come from the book's structure, not from page numbers.
- **Exact form only.** Watching `run` does not count `running` or `ran`, and `he` never matches inside `the`. Internal apostrophes and hyphens are part of the word: `can't` and `self-aware` are words of their own.
- It does **not** claim that you read or understood a word. It only records what was displayed.
- Possessives: KOReader's dictionary strips `'s` from a long-pressed word, so pressing `captain's` watches `captain`, and then only `captain` is counted.
- French: the book's language picks the rules. An elided article or pronoun is split off, so watching `homme` also counts `l'homme`, while `aujourd'hui` stays one word.

## Compatibility

| | Status |
|---|---|
| Reflowable EPUB, single-page view | Supported |
| KOReader v2025.08 and v2026.07.1 | Page reading tested against the real rendering engine on Linux arm64; menus and buttons tested only with stand-ins |
| Kindle with KOReader v2025.08 | Tested with the quick-test book |
| Kobo and other devices | Not tested yet; [reports welcome](../../issues) |
| Scroll mode, two-page view, fixed-layout EPUB, PDF, CBZ, scanned books | Not counted; the menu says why |
| Languages | English and French; other Latin-script languages use the English rules, untested |

## Install

1. Download `wordwatch.koplugin.zip` and its `.sha256` file from the [releases](../../releases).
2. Check the file: `shasum -a 256 -c wordwatch.koplugin.zip.sha256`.
3. Unzip it and copy the `wordwatch.koplugin` folder into KOReader's `plugins` folder. On a Kindle that is `koreader/plugins/`.
4. Restart KOReader.

To try it, open `wordwatch-quick-test.epub` from the release, a short invented story that uses the word *lantern* several times. `wordwatch-quick-test-fr.epub` does the same in French with *homme*.

## Use

- **Watch a word:** long-press it, then tap **Watch word** in the dictionary popup. If you selected it by dragging, as with `l'homme`, the button is in the selection menu.
- **See watched words on the page:** they get a dashed underline, unlike highlights. Turn this off in the menu with **Underline watched words**.
- **See a count:** long-press the word again; the button shows **Watched: N**. Tap it for details, **Mark learned**, **Stop watching** or **Delete**.
- **List and export:** main menu → Tools → **Word Watch**. **Watched words** lists everything by count. **Export CSV** and **Export JSON** write a file to KOReader's data folder, in `wordwatch/`.

Adding a word to Vocabulary Builder stays a separate, explicit action, through KOReader's own button.

Marking a word learned or stopping it keeps its history. Watching it again starts a new count from zero.

## Not yet

These are planned but not in this release:

- Sorting the list by last encounter, and filtering it by book.
- Dictionary and Vocabulary Builder buttons in the watched-word details. For now, use the dictionary popup itself, which already has KOReader's Add button.
- Showing counts from earlier tracking rounds after you watch a word again. They are kept in the database, but not listed or exported.
- General-language frequency, scroll mode, more languages and grouping word forms (`lantern` and `lanterns` count separately).

## Privacy

Everything stays on the device, in `settings/wordwatch.sqlite3`. Nothing is sent anywhere. Exports happen only when you ask, and they contain book titles but never file paths.

## Uninstall

Delete the `wordwatch.koplugin` folder. Your counts stay in `settings/wordwatch.sqlite3` and in any exports. Delete those files too if you want them gone.

## Development

You need LuaJIT, luacheck, StyLua and Python 3.

```sh
make setup   # downloads KOReader's SQLite binding once, checked by SHA-256
make check   # format check, lint, tests, package and test book
```

`tests/engine.lua` runs the page adapter against KOReader's real rendering engine. Run it with a KOReader Linux release's own LuaJIT, from its `lib/koreader` directory:

```sh
./luajit /path/to/repo/tests/engine.lua /path/to/repo /path/to/repo/dist/wordwatch-quick-test.epub
```

How the counting works, in detail: [docs/how-it-works.md](docs/how-it-works.md). To contribute, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
