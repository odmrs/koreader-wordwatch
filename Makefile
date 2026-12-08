# SPDX-License-Identifier: GPL-3.0-or-later
LUAJIT ?= luajit
LUACHECK ?= luacheck
STYLUA ?= stylua

.PHONY: setup test lint format format-check fixture package check

setup:
	python3 tests/setup_sqlite.py

test:
	$(LUAJIT) tests/run.lua

lint:
	$(LUACHECK) wordwatch.koplugin tests

format:
	$(STYLUA) wordwatch.koplugin tests

format-check:
	$(STYLUA) --check wordwatch.koplugin tests

fixture:
	python3 scripts/make_fixture.py dist/wordwatch-quick-test.epub
	python3 scripts/make_fixture.py dist/wordwatch-quick-test-fr.epub fr

package:
	python3 scripts/package.py dist

check: format-check lint test package fixture
