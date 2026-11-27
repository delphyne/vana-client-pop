# vana-client-pop: Pop, a Wide Scan watch for a monster to spawn, for vana-client.
#
#   make install      check and test the mod, then link this folder into vana-client's mods folder as "pop"
#   make uninstall    remove that link
#   make check        Lua syntax and stray globals (luac), mod.toml's rules (tools/check.py), then the tests
#   make test         the tests alone: test/run.lua under plain Lua (lib/ only; the client's API is not there)
#   make stubs        LuaLS stubs of the client's API into stubs/ (and a .luarc.json), for an editor (needs vana-client)
#
# The Python tool uses the standard library only (3.11 or newer, for tomllib).
#
# MODS_DIR overrides where the client keeps its mods; MOD_NAME the link's name, which is the mod's id (/lua load pop).

MOD_NAME ?= pop
PYTHON ?= python3
LUA ?= lua
LUAC ?= luac
# vana-client, for `make stubs`: the release build in a vana-client checkout beside this one by default.
VANA_CLIENT_REPO ?= $(CURDIR)/../vana-client
VANA_CLIENT ?= $(VANA_CLIENT_REPO)/target/release/vana-client

# vana-client's data folder (dirs::data_dir): macOS ~/Library/Application Support, Linux $XDG_DATA_HOME or
# ~/.local/share; its mods are in vana-client/mods there.
UNAME := $(shell uname -s)
ifeq ($(UNAME),Darwin)
  DATA_DIR := $(HOME)/Library/Application Support
else
  DATA_DIR := $(if $(XDG_DATA_HOME),$(XDG_DATA_HOME),$(HOME)/.local/share)
endif
MODS_DIR ?= $(DATA_DIR)/vana-client/mods
LINK = $(MODS_DIR)/$(MOD_NAME)
LUA_FILES := init.lua $(wildcard lib/*.lua)

.DEFAULT_GOAL := help
.PHONY: help install uninstall check check-python test stubs

help:
	@echo "make install     check and test the mod, then link it into $(MODS_DIR) as '$(MOD_NAME)'"
	@echo "make uninstall   remove that link"
	@echo "make check       Lua syntax and globals, mod.toml's rules, the tests"
	@echo "make test        the tests alone ($(LUA) test/run.lua)"
	@echo "make stubs       LuaLS stubs of the client's API (vana-client: $(VANA_CLIENT))"

check-python:
	@command -v $(PYTHON) >/dev/null || { echo "$(PYTHON) not found: install Python 3.11 or newer" >&2; exit 1; }
	@$(PYTHON) -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else "Python 3.11 or newer is needed (tomllib); found " + sys.version.split()[0])'

check: check-python
	@if command -v $(LUAC) >/dev/null; then \
	  for f in $(LUA_FILES); do $(LUAC) -p $$f || exit 1; done && echo "Lua syntax ok" && tools/check-globals.sh $(LUAC); \
	else \
	  echo "$(LUAC) not found, Lua syntax not checked"; \
	fi
	@$(PYTHON) -I tools/check.py mod.toml
	@$(MAKE) --no-print-directory test

test:
	@command -v $(LUA) >/dev/null || { echo "$(LUA) not found: the tests need a Lua 5.4 (or newer) interpreter" >&2; exit 1; }
	@$(LUA) test/run.lua

# A link, not a copy: `git pull` here updates the mod, and /lua reload $(MOD_NAME) loads it. An existing link is
# repointed; anything else under that name is left alone.
install: check
	@mkdir -p "$(MODS_DIR)"
	@if [ -L "$(LINK)" ]; then \
	  ln -sfn "$(CURDIR)" "$(LINK)" && echo "relinked $(LINK) -> $(CURDIR)"; \
	elif [ -e "$(LINK)" ]; then \
	  echo "$(LINK) exists and is not a link: move it away first, or install under another name: make install MOD_NAME=..." >&2; exit 1; \
	else \
	  ln -s "$(CURDIR)" "$(LINK)" && echo "linked $(LINK) -> $(CURDIR)"; \
	fi
	@echo "In the client: Config > Settings > Mods, switch on Pop, grant it packets.read and automation, then /lua load $(MOD_NAME) (or log in again)."

uninstall:
	@if [ -L "$(LINK)" ] && [ "$$(readlink "$(LINK)")" = "$(CURDIR)" ]; then \
	  rm "$(LINK)" && echo "removed $(LINK)"; \
	elif [ -e "$(LINK)" ] || [ -L "$(LINK)" ]; then \
	  echo "$(LINK) is not a link to this folder; left alone" >&2; exit 1; \
	else \
	  echo "$(LINK) is not installed"; \
	fi

stubs:
	@[ -x "$(VANA_CLIENT)" ] || { echo "$(VANA_CLIENT) not found: build vana-client, or make stubs VANA_CLIENT_REPO=/path/to/vana-client" >&2; exit 1; }
	@mkdir -p stubs && "$(VANA_CLIENT)" lua-stubs --out stubs/vana.lua 2>/dev/null
	@printf '{\n  "runtime.version": "Lua 5.4",\n  "workspace.library": ["stubs"],\n  "workspace.ignoreDir": ["stubs"]\n}\n' > .luarc.json
	@echo "stubs/vana.lua and .luarc.json written (both ignored by git)"
