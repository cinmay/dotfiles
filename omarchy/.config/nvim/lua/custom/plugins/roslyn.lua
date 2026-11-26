-- C# language server (Roslyn, the same server VS Code's C# extension uses).
--
-- The server itself is not installed by Mason: the Mason package lags behind
-- the version this plugin needs. Install it as a .NET tool from Microsoft's
-- feed instead (see the WSL section of the dotfiles README); the plugin finds
-- `roslyn-language-server` on PATH.
--
-- Keymaps, completion and format on save come from the shared LSP setup in
-- lsp.lua and conform. Formatting follows each repository's .editorconfig.
-- `:Roslyn target` switches solution when a repository has more than one.
--
-- Tests: each test gets "Run Test" and "Debug Test" lenses; `grx` (Neovim's
-- default) runs the lens on the cursor line. Debugging uses the coreclr
-- adapter from debug.lua.
return {
	"seblyng/roslyn.nvim",
	ft = "cs",
	config = function()
		vim.lsp.config("roslyn", {
			settings = {
				["csharp|code_lens"] = {
					dotnet_enable_tests_code_lens = true,
				},
			},
			on_attach = function(_, bufnr)
				vim.lsp.codelens.enable(true, { bufnr = bufnr })
			end,
		})
		require("roslyn").setup({})
	end,
}
