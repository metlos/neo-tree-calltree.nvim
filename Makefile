BUSTED = /home/.luarocks/lib/luarocks/rocks-5.1/busted/2.3.0-1/bin/busted
NVIM = /opt/nvim/wrappers/nvim
STYLUA = /tmp/stylua
# neo-tree source tree (read-only) + its dependencies nui/plenary, for headless tests
LPATH = ./lua/?.lua;./lua/?/init.lua;/srcs/neo-tree.nvim/lua/?.lua;/srcs/neo-tree.nvim/lua/?/init.lua;/tmp/nui.nvim/lua/?.lua;/tmp/nui.nvim/lua/?/init.lua;/tmp/plenary.nvim/lua/?.lua;/tmp/plenary.nvim/lua/?/init.lua

test:
	$(NVIM) --headless -u NONE -l $(BUSTED) -m "$(LPATH)" tests/calltree

format:
	$(STYLUA) lua/ tests/

format_check:
	$(STYLUA) --check lua/ tests/

.PHONY: test format format_check
