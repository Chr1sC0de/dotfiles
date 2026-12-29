-- blink capabilities
local capabilities = require("blink.cmp").get_lsp_capabilities({
	textDocument = {
		foldingRange = {
			dynamicRegistration = false,
			lineFoldingOnly = true,
		},
	},
})

-- global defaults
vim.lsp.config("*", {
	capabilities = capabilities,
	root_markers = { ".git" },
})

-- c++

vim.lsp.config("clangd", {
	cmd = {
		"clangd",
		"--query-driver=/usr/bin/g++,/usr/bin/clang++,/usr/bin/c++",
	},

	root_dir = vim.fs.root(0, {
		"compile_commands.json",
		"build/compile_commands.json",
		"CMakeLists.txt",
		".git",
	}),
})

-- python

-- Optional: Only required if you need to update the language server settings

vim.lsp.config("ty", {
	capabilities = {
		workspace = {
			didChangeWatchedFiles = {
				dynamicRegistration = true,
				relativePatternSupport = true,
			},
		},
	},
	settings = {
		ty = {
			diagnosticMode = "workspace",
		},
	},
})

vim.lsp.config("zuban", {
	name = "zuban",
	cmd = { "zuban", "server" },
	root_markers = { "pyproject.toml", ".git" },
	filetypes = { "python" },
})

vim.lsp.config("ruff", {
	filetypes = { "python" },
})

-- json
vim.lsp.config("jsonls", {
	-- Load the catalog only when this language server actually starts.
	before_init = function(_, config)
		config.settings.json.schemas = require("schemastore").json.schemas()
	end,
	cmd = { "vscode-json-language-server", "--stdio" },
	filetypes = { "json", "jsonc", "json5" },
	settings = {
		json = {
			format = { enable = true },
			validate = { enable = true },
		},
	},
})

-- yaml
vim.lsp.config("yamlls", {
	-- Load the catalog only when this language server actually starts.
	before_init = function(_, config)
		config.settings.yaml.schemas = require("schemastore").yaml.schemas()
	end,
	settings = {
		yaml = {
			format = { enable = false },
			schemaStore = {
				enable = false,
				url = "",
			},
		},
	},
})

-- diagnostics
vim.diagnostic.config({
	underline = true,
	update_in_insert = false,
	severity_sort = true,
	float = {
		border = "rounded",
		source = true,
	},
	signs = {
		text = {
			[vim.diagnostic.severity.ERROR] = "󰅚 ",
			[vim.diagnostic.severity.WARN] = "󰀪 ",
			[vim.diagnostic.severity.INFO] = "󰋽 ",
			[vim.diagnostic.severity.HINT] = "󰌶 ",
		},
		numhl = {
			[vim.diagnostic.severity.ERROR] = "ErrorMsg",
			[vim.diagnostic.severity.WARN] = "WarningMsg",
		},
	},
})

-- enable servers
vim.lsp.enable({
	-- configs
	"tombi",
	"codebook",
	"jsonls",
	"dockerls",
	"yamlls",

	-- rust
	"rust-analyzer",

	-- python
	"ty",
	"ruff",

	-- lua
	"lua_ls",

	-- markdown
	"marksman",
	-- "markdown_oxide",

	-- bash
	"bashls",

	-- r
	"r_language_server",

	-- treesitter
	"ts_query_ls",

	-- c++
	"neocmake",
	"clangd",
	"just",

	-- jinja
	"jinja_lsp",
})
