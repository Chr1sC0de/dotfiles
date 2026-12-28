OBSIDIAN_VAULT = os.getenv("OBSIDIAN_VAULT") or ""

return {
	"obsidian-nvim/obsidian.nvim",
	version = "*", -- recommended, use latest release instead of latest commit
	enabled = not (OBSIDIAN_VAULT == ""),
	lazy = vim.fs.normalize(vim.fn.getcwd())
		~= vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(OBSIDIAN_VAULT), ":p")),
	-- ft = "markdown",
	-- Replace the above line with this if you only want to load obsidian.nvim for markdown files in your vault:
	event = {
		-- If you want to use the home shortcut '~' here you need to call 'vim.fn.expand'.
		-- E.g. "BufReadPre " .. vim.fn.expand "~" .. "/my-vault/*.md"
		-- refer to `:h file-pattern` for more examples
		"BufReadPre " .. OBSIDIAN_VAULT .. "/*.md",
		"BufNewFile " .. OBSIDIAN_VAULT .. "/*.md",
	},
	dependencies = {
		-- Required.
		"nvim-lua/plenary.nvim",
		-- see below for full list of optional dependencies 👇
	},
	config = function()
		require("obsidian").setup({
			legacy_commands = false,
			workspaces = {
				{
					name = "personal",
					path = OBSIDIAN_VAULT,
				},
			},
			notes_subdir = "inbox",
			new_notes_location = "notes_subdir",
			note_id_func = function(title, dir)
				if not title or title == "" then
					return require("obsidian.builtin").zettel_id()
				end

				local id, suffix = title, 2
				while dir and (dir / id):with_suffix(".md", true):exists() do
					id = string.format("%s-%d", title, suffix)
					suffix = suffix + 1
				end
				return id
			end,
			daily_notes = {
				folder = "daily-notes",
				date_format = "YYYY-MM-DD",
			},
			link = { style = "markdown", format = "relative" },
			-- The vault's GFM formatter does not preserve YAML frontmatter.
			frontmatter = { enabled = false },
			ui = { enable = true },
		})
		vim.keymap.set("n", "<leader>ot", "<cmd>Obsidian tags<cr>", { desc = "Obsidian Tags" })
		vim.keymap.set("n", "<leader>on", "<cmd>Obsidian new<cr>", { desc = "Obsidian New" })
		vim.keymap.set("n", "<leader>faa", "<cmd>Obsidian search #<cr>", { desc = "Obsidian Search headings" })
	end,
}
