-- Run: nvim --headless -u NONE -i NONE -l config/nvim/tests/treesitter_demand_test.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/config/nvim")
local installed, jobs, messages = {}, {}, {}
local cfg = { ensure_installed = { "lua", "python", "markdown", "bash" } }
package.loaded["tree-sitter-manager.config"] = { cfg = cfg }
local b = {
	installed = function(lang)
		return installed[lang] == true
	end,
	languages = function(selected)
		local result = vim.deepcopy(selected or cfg.ensure_installed)
		if vim.tbl_contains(result, "markdown") then
			table.insert(result, "markdown_inline")
		end
		return result
	end,
}
package.loaded["core.treesitter-backend"] = b
local bg = {}
bg.start = function(mode, languages)
	assert(mode == "ensure")
	assert(not bg.active or bg.active.done, "workers must be serialized")
	local job = { done = false, languages = languages }
	jobs[#jobs + 1], bg.active = job, job
	return job
end
package.loaded["core.treesitter-background"] = bg
vim.notify = function(message)
	table.insert(messages, message)
end
local demand = require("core.treesitter-demand")
local function wait_for(predicate)
	assert(vim.wait(2000, predicate, 10), "queue timed out")
end
local function finish(success)
	local job = bg.active
	if success then
		for _, lang in ipairs(job.languages) do
			installed[lang] = true
		end
	end
	job.code, job.done = success and 0 or 1, true
end
local function buffer(ft, buftype)
	local buf = vim.api.nvim_create_buf(true, false)
	vim.bo[buf].filetype, vim.bo[buf].buftype = ft, buftype or ""
	return buf
end
local lua = buffer("lua")
demand.open(lua)
demand.open(lua)
wait_for(function()
	return #jobs == 1
end)
assert(vim.deep_equal(jobs[1].languages, { "lua" }))
local python = buffer("python")
demand.open(python)
demand.open(buffer("python"))
finish(true)
wait_for(function()
	return #jobs == 2
end)
assert(vim.deep_equal(jobs[2].languages, { "python" }), "requests during active worker must survive")
finish(false)
vim.wait(250)
demand.open(buffer("python"))
vim.wait(250)
assert(#jobs == 2, "failed language must not loop")
demand.request({ "python" }, true)
wait_for(function()
	return #jobs == 3
end)
finish(true)
vim.wait(250)
demand.open(buffer("lua"))
demand.open(buffer("unsupported"))
demand.open(buffer("bash", "nofile"))
vim.g.dotfiles_ts_auto_install = false
demand.open(buffer("bash"))
vim.wait(250)
assert(#jobs == 3, "warm/unsupported/special/disabled buffers must not spawn")
vim.g.dotfiles_ts_auto_install = nil
assert(not pcall(demand.request, { "unsupported" }, true))

-- Fence discovery runs once after Markdown becomes available, not on revisits.
local scans = 0
local real_fences = demand.fence_languages
demand.fence_languages = function()
	scans = scans + 1
	return { "bash" }
end
local md = buffer("markdown")
demand.open(md)
wait_for(function()
	return #jobs == 4
end)
assert(vim.tbl_contains(jobs[4].languages, "markdown_inline"), "include dependencies")
assert(scans == 0, "wait for Markdown parser")
finish(true)
wait_for(function()
	return #jobs == 5
end)
assert(scans == 1 and vim.deep_equal(jobs[5].languages, { "bash" }))
finish(true)
vim.wait(250)
demand.open(md)
vim.wait(250)
assert(scans == 1 and #jobs == 5, "no rescanning on edits or revisits")

-- Exercise discovery against real Markdown syntax, without injected parsers.
demand.fence_languages = real_fences
vim.opt.runtimepath:append(vim.fn.stdpath("data") .. "/site")
vim.api.nvim_buf_set_lines(md, 0, -1, false, {
	"```python",
	"print(1)",
	"```",
	"~~~bash",
	"echo ok",
	"~~~",
	"```not_allowed",
	"text",
	"```",
})
local languages = demand.fence_languages(md)
table.sort(languages)
assert(vim.deep_equal(languages, { "bash", "python" }), vim.inspect(languages))
assert(#messages == 0, "normal operation must be silent")
print("treesitter_demand_test.lua: ok")
