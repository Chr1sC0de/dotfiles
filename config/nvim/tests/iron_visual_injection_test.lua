-- Integration test: requires installed Iron, Markdown and Python parsers.
vim.opt.runtimepath:append(vim.fn.expand("~/.local/share/nvim/site"))
vim.opt.runtimepath:append(vim.fn.expand("~/.local/share/nvim/lazy/iron.nvim"))
dofile("config/nvim/lua/plugins/iron-nvim.lua").config()

local iron = require("iron.core")
local sent
iron.send = function(ft, data)
	sent = { ft = ft, data = data }
end

local function select_and_send(lines, first, last)
	vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
	vim.bo.filetype = "markdown"
	vim.api.nvim_win_set_cursor(0, { first, 0 })
	vim.cmd("normal! V" .. (last - first) .. "j")
	iron.visual_send()
end

select_and_send({ "```python", "print(1)", "print(2)", "```" }, 2, 3)
assert(sent.ft == "python", "multiline visual selection should use the Python REPL")
assert(vim.deep_equal(sent.data, { "print(1)", "print(2)" }))

select_and_send({ "```python", "print(1)", "```", "", "```python", "print(2)", "```" }, 2, 6)
assert(sent.ft == nil, "selection spanning separate fences must not be routed as Python")
print("iron_visual_injection_test.lua: ok")
