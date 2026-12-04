-- On-demand policy. The existing worker remains the sole artifact writer.
local M = {}
local pending, failed, seen, markdown = {}, {}, {}, {}
local scheduled = false
local owned
local function backend()
	return require("core.treesitter-backend")
end
local function allowed(lang)
	return lang and vim.tbl_contains(require("tree-sitter-manager.config").cfg.ensure_installed, lang)
end
local function automatic()
	return vim.g.dotfiles_ts_auto_install ~= false
end

-- Read Markdown's language nodes, not injected child trees: the latter don't
-- exist until the corresponding language's parser has been installed.
function M.fence_languages(buf)
	local parser = vim.treesitter.get_parser(buf, "markdown")
	local trees = parser:parse()
	local result = {}
	local function walk(node)
		if node:type() == "fenced_code_block" then
			for child in node:iter_children() do
				if child:type() == "info_string" then
					local text = vim.treesitter.get_node_text(child, buf)
					local ft = text:match("^%s*([%w_+%-]+)")
					local lang = ft and (vim.treesitter.language.get_lang(ft) or ft)
					if allowed(lang) then
						result[lang] = true
					end
				end
			end
			return
		end
		for child in node:iter_children() do
			walk(child)
		end
	end
	for _, tree in ipairs(trees or {}) do
		walk(tree:root())
	end
	return vim.tbl_keys(result)
end

local function enqueue(languages, retry)
	for _, lang in ipairs(languages) do
		assert(allowed(lang), "Tree-sitter language is not allowed: " .. tostring(lang))
		-- Dependencies need not appear explicitly in the allowlist.
		for _, dependency in ipairs(backend().languages({ lang })) do
			if retry then
				failed[dependency] = nil
			end
			if not failed[dependency] and not backend().installed(dependency) then
				pending[dependency] = true
			end
		end
	end
end

local function scan_markdown()
	for buf in pairs(markdown) do
		if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].filetype ~= "markdown" then
			markdown[buf] = nil
		elseif backend().installed("markdown") then
			markdown[buf] = nil
			if automatic() then
				local ok, languages = pcall(M.fence_languages, buf)
				if ok then
					enqueue(languages, false)
				end
			end
		end
	end
end

local pump
local function schedule()
	if scheduled then
		return
	end
	scheduled = true
	vim.defer_fn(function()
		scheduled = false
		pump()
	end, 100)
end

pump = function()
	local bg = require("core.treesitter-background")
	if owned and owned.job.done then
		if owned.job.code ~= 0 then
			-- The worker fails fast: suppress the batch until explicit retry or
			-- the next session, rather than repeatedly launching a broken job.
			for _, lang in ipairs(owned.languages) do
				failed[lang] = true
			end
		end
		owned = nil
	end
	scan_markdown()
	if bg.active and not bg.active.done then
		schedule()
		return
	end
	local languages = {}
	for lang in pairs(pending) do
		pending[lang] = nil
		if not failed[lang] and not backend().installed(lang) then
			table.insert(languages, lang)
		end
	end
	if #languages == 0 then
		return
	end
	table.sort(languages)
	local ok, job = pcall(bg.start, "ensure", languages)
	if not ok then
		for _, lang in ipairs(languages) do
			failed[lang] = true
		end
		vim.notify(
			"Tree-sitter install failed: " .. tostring(job) .. "; retry with :DotfilesTSInstall",
			vim.log.levels.ERROR
		)
		return
	end
	owned = { job = job, languages = languages }
	schedule()
end

function M.request(languages, retry)
	enqueue(languages, retry)
	schedule()
end

function M.open(buf)
	if not automatic() or not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
		return
	end
	local ft = vim.bo[buf].filetype
	if ft == "" or seen[buf] == ft then
		return
	end
	seen[buf] = ft
	local lang = vim.treesitter.language.get_lang(ft) or ft
	if not allowed(lang) then
		return
	end
	if lang == "markdown" then
		markdown[buf] = true
	end
	M.request({ lang }, false)
end

function M.setup()
	local group = vim.api.nvim_create_augroup("dotfiles-treesitter-demand", { clear = true })
	vim.api.nvim_create_autocmd({ "FileType", "BufReadPost", "BufNewFile" }, {
		group = group,
		callback = function(event)
			M.open(event.buf)
		end,
	})
	vim.api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
		group = group,
		callback = function(event)
			seen[event.buf], markdown[event.buf] = nil, nil
		end,
	})
	vim.api.nvim_create_user_command("DotfilesTSInstall", function(opts)
		local languages = opts.fargs
		if #languages == 0 then
			local ft = vim.bo.filetype
			languages = { vim.treesitter.language.get_lang(ft) or ft }
		end
		M.request(languages, true)
	end, {
		nargs = "*",
		force = true,
		complete = function()
			return require("tree-sitter-manager.config").cfg.ensure_installed
		end,
		desc = "Install or retry allowed Tree-sitter languages (default: current buffer)",
	})
	vim.schedule(function()
		for _, buf in ipairs(vim.api.nvim_list_bufs()) do
			M.open(buf)
		end
	end)
end

return M
