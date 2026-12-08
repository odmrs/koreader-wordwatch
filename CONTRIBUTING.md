# Contributing

Thanks for helping. Issues and pull requests are welcome.

## Before you open a pull request

- Run `make setup` once, then `make check`. Everything must pass.
- Add a test that fails without your change.
- Use only invented text in tests and screenshots. Never add passages from real books, personal paths, device serial numbers or keys.
- Keep runtime code to modules KOReader already ships.

## Adding a language

A language module lives in `wordwatch.koplugin/wordwatch/languages/` and exposes:

- `code`: a short language code, such as `"en"`.
- `normalize(text)`: returns the normalized word, or `nil` and an error when `text` is not a single word.
- `tokens(text)`: returns a list of `{ word, start, finish }`, with byte positions in `text`.

Register it in `wordwatch.koplugin/wordwatch/languages.lua`, so books tagged with that language use it. A token may also carry `unit_start` and `skip` when the word starts inside the engine's word, as French does after `l'`. Add tests for its word boundaries, as `tests/test_core.lua` does for English and French.

## Reporting device results

Device reports are very useful, because the plugin has not been tested on every reader. Please say which device, firmware and KOReader version you used, and whether the counts matched what you expected with `wordwatch-quick-test.epub`.
