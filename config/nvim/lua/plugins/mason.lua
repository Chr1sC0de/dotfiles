return {
	"mason-org/mason.nvim",
	enabled = not vim.g.vscode,
	opts = {
		PATH = "append",
		ui = {
			border = "rounded",
			icons = {
				package_installed = "✓",
				package_pending = "➜",
				package_uninstalled = "✗",
			},
		},
	},
}
