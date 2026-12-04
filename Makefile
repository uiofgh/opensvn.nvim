PLENARY_PATH ?= $(HOME)/.local/share/nvim/lazy/plenary.nvim

.PHONY: test fmt

test:
	PLENARY_PATH=$(PLENARY_PATH) nvim --headless --noplugin -i NONE -u tests/minimal_init.lua \
		-c "lua require('plenary.test_harness').test_directory('tests', {minimal_init='tests/minimal_init.lua', timeout=180000})" \
		-c "qa!"

fmt:
	stylua lua plugin tests
