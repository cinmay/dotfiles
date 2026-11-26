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
return {
	"seblyng/roslyn.nvim",
	ft = "cs",
	opts = {},
}
