.PHONY: test

NVIM ?= nvim

test:
	NVIM_LOG_FILE=/dev/null $(NVIM) --headless --clean -n -i NONE --cmd "set rtp+=." -l tests/run.lua
